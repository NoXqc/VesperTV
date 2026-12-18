// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "include/media_kit_video/texture_gl.h"

#include <epoxy/gl.h>
#include <epoxy/egl.h>

// EGLImage extension function pointers
typedef EGLImageKHR (*PFNEGLCREATEIMAGEKHRPROC)(EGLDisplay dpy, EGLContext ctx, EGLenum target, EGLClientBuffer buffer, const EGLint *attrib_list);
typedef EGLBoolean (*PFNEGLDESTROYIMAGEKHRPROC)(EGLDisplay dpy, EGLImageKHR image);
typedef void (*PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)(GLenum target, GLeglImageOES image);

// Define the extension functions
#ifndef eglCreateImageKHR
static PFNEGLCREATEIMAGEKHRPROC eglCreateImageKHR = NULL;
#endif
#ifndef eglDestroyImageKHR
static PFNEGLDESTROYIMAGEKHRPROC eglDestroyImageKHR = NULL;
#endif
#ifndef glEGLImageTargetTexture2DOES
static PFNGLEGLIMAGETARGETTEXTURE2DOESPROC glEGLImageTargetTexture2DOES = NULL;
#endif

static void init_egl_image_extensions() {
  static gboolean initialized = FALSE;
  if (!initialized) {
    eglCreateImageKHR = (PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
    eglDestroyImageKHR = (PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
    glEGLImageTargetTexture2DOES = (PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)eglGetProcAddress("glEGLImageTargetTexture2DOES");
    initialized = TRUE;
  }
}

// EGL fence sync (EGL_KHR_fence_sync, EGL_KHR_wait_sync): Flutter's context
// waits for mpv's frame on the GPU before reading it. Two contexts that share
// an EGLImage are not kept in step by glFlush alone (torn or late frames on
// NVIDIA and Intel). Own names: epoxy's dispatch is left alone.
typedef EGLSyncKHR (*MediaKitCreateSync)(EGLDisplay, EGLenum, const EGLint*);
typedef EGLBoolean (*MediaKitDestroySync)(EGLDisplay, EGLSyncKHR);
typedef EGLint (*MediaKitClientWaitSync)(EGLDisplay, EGLSyncKHR, EGLint, EGLTimeKHR);
typedef EGLint (*MediaKitWaitSync)(EGLDisplay, EGLSyncKHR, EGLint);
static MediaKitCreateSync media_kit_create_sync = NULL;
static MediaKitDestroySync media_kit_destroy_sync = NULL;
static MediaKitClientWaitSync media_kit_client_wait_sync = NULL;
static MediaKitWaitSync media_kit_wait_sync = NULL;

// Names of Flutter's textures (made in Flutter's context on its raster
// thread) whose |TextureGL| went away on the platform thread, where Flutter's
// context is never current: deleted the next time a frame is drawn in that
// context. Guarded by |video_output_gl_lock|.
typedef struct {
  EGLContext context;
  guint32 name;
} TextureGLPendingName;

static GArray* texture_gl_pending_names = NULL;

static void texture_gl_queue_name_locked(EGLContext context, guint32 name) {
  if (name == 0 || context == EGL_NO_CONTEXT) {
    return;
  }
  if (texture_gl_pending_names == NULL) {
    texture_gl_pending_names =
        g_array_new(FALSE, FALSE, sizeof(TextureGLPendingName));
  }
  TextureGLPendingName pending{context, name};
  g_array_append_val(texture_gl_pending_names, pending);
}

static void texture_gl_delete_pending_names_locked() {
  if (texture_gl_pending_names == NULL) {
    return;
  }
  EGLContext current = eglGetCurrentContext();
  for (guint i = 0; i < texture_gl_pending_names->len;) {
    TextureGLPendingName* pending =
        &g_array_index(texture_gl_pending_names, TextureGLPendingName, i);
    if (pending->context == current) {
      glDeleteTextures(1, &pending->name);
      g_array_remove_index_fast(texture_gl_pending_names, i);
    } else {
      i++;
    }
  }
}

struct _TextureGL {
  FlTextureGL parent_instance;
  guint32 name;              // Flutter's texture name (in Flutter's context)
  EGLContext name_context;   // The EGL context |name| was made in
  gboolean name_is_image;    // |name| reads |egl_image| (else 1x1 stand-in)
  guint32 fbo;               // mpv's FBO
  guint32 mpv_texture;       // mpv's texture (render target, never exported)
  guint32 export_texture;    // Copy of each frame, the EGLImage's source
  EGLImageKHR egl_image;     // EGLImage for sharing between contexts
  gboolean fence_sync;       // EGL_KHR_fence_sync usable on this display
  gboolean wait_sync;        // EGL_KHR_wait_sync usable on this display
  gboolean display_checked;  // Flutter's display compared with mpv's
  gboolean render_failed;    // mpv's context could not be made current
  guint32 current_width;
  guint32 current_height;
  VideoOutput* video_output;
};

G_DEFINE_TYPE(TextureGL, texture_gl, fl_texture_gl_get_type())

static void texture_gl_init(TextureGL* self) {
  self->name = 0;
  self->name_context = EGL_NO_CONTEXT;
  self->name_is_image = FALSE;
  self->fbo = 0;
  self->mpv_texture = 0;
  self->export_texture = 0;
  self->egl_image = EGL_NO_IMAGE_KHR;
  self->fence_sync = FALSE;
  self->wait_sync = FALSE;
  self->display_checked = FALSE;
  self->render_failed = FALSE;
  self->current_width = 1;
  self->current_height = 1;
  self->video_output = NULL;
}

static void texture_gl_dispose(GObject* object) {
  TextureGL* self = TEXTURE_GL(object);
  // mpv's objects went in texture_gl_release (with mpv's context current), or
  // with mpv's context. Flutter's name can only go in Flutter's context.
  video_output_gl_lock();
  texture_gl_queue_name_locked(self->name_context, self->name);
  video_output_gl_unlock();
  self->name = 0;
  self->video_output = NULL;
  G_OBJECT_CLASS(texture_gl_parent_class)->dispose(object);
}

static void texture_gl_class_init(TextureGLClass* klass) {
  FL_TEXTURE_GL_CLASS(klass)->populate = texture_gl_populate_texture;
  G_OBJECT_CLASS(klass)->dispose = texture_gl_dispose;
}

TextureGL* texture_gl_new(VideoOutput* video_output) {
  init_egl_image_extensions();
  TextureGL* self = TEXTURE_GL(g_object_new(texture_gl_get_type(), NULL));
  self->video_output = video_output;
  // Called with mpv's isolated context current (video_output_new).
  EGLDisplay display = video_output_get_egl_display(video_output);
  if (epoxy_has_egl_extension(display, "EGL_KHR_fence_sync") &&
      epoxy_has_gl_extension("GL_OES_EGL_sync")) {
    media_kit_create_sync =
        (MediaKitCreateSync)eglGetProcAddress("eglCreateSyncKHR");
    media_kit_destroy_sync =
        (MediaKitDestroySync)eglGetProcAddress("eglDestroySyncKHR");
    media_kit_client_wait_sync =
        (MediaKitClientWaitSync)eglGetProcAddress("eglClientWaitSyncKHR");
    self->fence_sync = media_kit_create_sync != NULL &&
                       media_kit_destroy_sync != NULL &&
                       media_kit_client_wait_sync != NULL;
    if (self->fence_sync &&
        epoxy_has_egl_extension(display, "EGL_KHR_wait_sync")) {
      media_kit_wait_sync =
          (MediaKitWaitSync)eglGetProcAddress("eglWaitSyncKHR");
      self->wait_sync = media_kit_wait_sync != NULL;
    }
  }
  return self;
}

void texture_gl_release(TextureGL* self,
                        EGLDisplay display,
                        gboolean context_current) {
  if (context_current) {
    if (self->mpv_texture != 0) {
      glDeleteTextures(1, &self->mpv_texture);
    }
    if (self->export_texture != 0) {
      glDeleteTextures(1, &self->export_texture);
    }
    if (self->fbo != 0) {
      glDeleteFramebuffers(1, &self->fbo);
    }
  }
  // Without mpv's context current they go with it (eglDestroyContext).
  self->mpv_texture = 0;
  self->export_texture = 0;
  self->fbo = 0;
  if (self->egl_image != EGL_NO_IMAGE_KHR) {
    eglDestroyImageKHR(display, self->egl_image);
    self->egl_image = EGL_NO_IMAGE_KHR;
  }
  texture_gl_queue_name_locked(self->name_context, self->name);
  self->name = 0;
  self->name_is_image = FALSE;
  self->video_output = NULL;
}

// (Re)makes mpv's render target and the exported copy at |width| x |height|.
// mpv's context is current.
static void texture_gl_make_targets(TextureGL* self,
                                    EGLDisplay egl_display,
                                    EGLContext egl_context,
                                    gint32 width,
                                    gint32 height) {
  if (self->mpv_texture != 0) {
    glDeleteTextures(1, &self->mpv_texture);
  }
  if (self->export_texture != 0) {
    glDeleteTextures(1, &self->export_texture);
  }
  if (self->fbo != 0) {
    glDeleteFramebuffers(1, &self->fbo);
  }
  if (self->egl_image != EGL_NO_IMAGE_KHR) {
    eglDestroyImageKHR(egl_display, self->egl_image);
    self->egl_image = EGL_NO_IMAGE_KHR;
  }

  // mpv renders into a texture no EGLImage refers to: on Mesa, a texture made
  // an EGLImage stopped receiving mpv's renders (black picture, no GL error:
  // media-kit/media-kit#1463). Each frame is copied into |export_texture|.
  glGenTextures(1, &self->mpv_texture);
  glBindTexture(GL_TEXTURE_2D, self->mpv_texture);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0, GL_RGBA,
               GL_UNSIGNED_BYTE, NULL);

  glGenFramebuffers(1, &self->fbo);
  glBindFramebuffer(GL_FRAMEBUFFER, self->fbo);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                         self->mpv_texture, 0);
  GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
  if (status != GL_FRAMEBUFFER_COMPLETE) {
    g_printerr("media_kit: TextureGL: mpv's framebuffer is incomplete: 0x%x\n",
               status);
  }
  glBindFramebuffer(GL_FRAMEBUFFER, 0);

  glGenTextures(1, &self->export_texture);
  glBindTexture(GL_TEXTURE_2D, self->export_texture);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0, GL_RGBA,
               GL_UNSIGNED_BYTE, NULL);
  glBindTexture(GL_TEXTURE_2D, 0);

  EGLint egl_image_attribs[] = {EGL_NONE};
  self->egl_image = eglCreateImageKHR(
      egl_display, egl_context, EGL_GL_TEXTURE_2D_KHR,
      (EGLClientBuffer)(guintptr)self->export_texture, egl_image_attribs);
  if (self->egl_image == EGL_NO_IMAGE_KHR) {
    g_printerr("media_kit: TextureGL: No EGLImage of the frame. Error: 0x%x\n",
               eglGetError());
  }
}

gboolean texture_gl_populate_texture(FlTextureGL* texture,
                                     guint32* target,
                                     guint32* name,
                                     guint32* width,
                                     guint32* height,
                                     GError** error) {
  TextureGL* self = TEXTURE_GL(texture);
  // Runs on Flutter's raster thread, with Flutter's EGL context current.
  video_output_gl_lock();
  // Names of textures that went away, made in this context.
  texture_gl_delete_pending_names_locked();
  // NULL once the output went away (texture_gl_release).
  VideoOutput* video_output = self->video_output;

  gint32 required_width =
      video_output != NULL ? (gint32)video_output_get_width(video_output) : 0;
  gint32 required_height =
      video_output != NULL ? (gint32)video_output_get_height(video_output) : 0;

  if (required_width > 0 && required_height > 0 && !self->render_failed) {
    EGLDisplay flutter_display = eglGetCurrentDisplay();
    EGLContext flutter_context = eglGetCurrentContext();
    EGLSurface flutter_draw = eglGetCurrentSurface(EGL_DRAW);
    EGLSurface flutter_read = eglGetCurrentSurface(EGL_READ);

    EGLDisplay egl_display = video_output_get_egl_display(video_output);
    EGLContext egl_context = video_output_get_egl_context(video_output);
    mpv_render_context* render_context =
        video_output_get_render_context(video_output);

    if (!self->display_checked) {
      self->display_checked = TRUE;
      // The EGLImage is only valid on the display it was made on.
      if (flutter_display != egl_display) {
        g_printerr(
            "media_kit: TextureGL: Flutter draws on EGL display %p, mpv on %p: "
            "the picture may stay black.\n",
            flutter_display, egl_display);
      }
    }

    gboolean resize = !self->name_is_image ||
                      self->current_width != (guint32)required_width ||
                      self->current_height != (guint32)required_height;

    // Switch to mpv's isolated context
    if (!eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                        egl_context)) {
      g_printerr(
          "media_kit: TextureGL: mpv's EGL context could not be made current. "
          "Error: 0x%x\n",
          eglGetError());
      self->render_failed = TRUE;
      eglMakeCurrent(flutter_display, flutter_draw, flutter_read,
                     flutter_context);
    } else {
      if (resize) {
        texture_gl_make_targets(self, egl_display, egl_context,
                                required_width, required_height);
        // Without the EGLImage Flutter can't see the frames: stop here (the
        // check in video_output_new makes this unlikely).
        self->render_failed = self->egl_image == EGL_NO_IMAGE_KHR;
      }

      // Render mpv frame to mpv's texture. BLOCK_FOR_TARGET_TIME 0: mpv would
      // otherwise hold Flutter's raster thread until the frame's display
      // time, which media_kit never reports (media-kit/media-kit#1440).
      mpv_opengl_fbo fbo{(gint32)self->fbo, required_width, required_height,
                         0};
      int flip_y = 0;
      int block_for_target_time = 0;
      mpv_render_param params[] = {
          {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
          {MPV_RENDER_PARAM_FLIP_Y, &flip_y},
          {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block_for_target_time},
          {MPV_RENDER_PARAM_INVALID, NULL},
      };
      mpv_render_context_render(render_context, params);

      // The frame into the exported texture (OpenGL ES 2.0, and unlike a
      // blit not affected by a scissor test mpv may leave on).
      glBindFramebuffer(GL_FRAMEBUFFER, self->fbo);
      glBindTexture(GL_TEXTURE_2D, self->export_texture);
      glCopyTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 0, 0, required_width,
                          required_height);
      glBindTexture(GL_TEXTURE_2D, 0);
      glBindFramebuffer(GL_FRAMEBUFFER, 0);

      EGLSyncKHR sync = EGL_NO_SYNC_KHR;
      if (self->fence_sync) {
        sync = media_kit_create_sync(egl_display, EGL_SYNC_FENCE_KHR, NULL);
      }
      // Submits the frame's commands (and the fence) to the GPU.
      glFlush();

      // Restore Flutter's context
      eglMakeCurrent(flutter_display, flutter_draw, flutter_read,
                     flutter_context);

      if (sync != EGL_NO_SYNC_KHR) {
        if (self->wait_sync) {
          // Flutter's context waits on the GPU, the raster thread does not.
          media_kit_wait_sync(egl_display, sync, 0);
        } else {
          media_kit_client_wait_sync(egl_display, sync,
                                     EGL_SYNC_FLUSH_COMMANDS_BIT_KHR,
                                     (EGLTimeKHR)50000000);  // 50 ms
        }
        media_kit_destroy_sync(egl_display, sync);
      }

      if (resize && self->egl_image != EGL_NO_IMAGE_KHR) {
        // Flutter's texture reading the EGLImage, in Flutter's context (the
        // 1x1 stand-in made before the first frame goes too).
        if (self->name != 0) {
          glDeleteTextures(1, &self->name);
        }
        glGenTextures(1, &self->name);
        self->name_context = flutter_context;
        glBindTexture(GL_TEXTURE_2D, self->name);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, self->egl_image);
        glBindTexture(GL_TEXTURE_2D, 0);
        self->name_is_image = TRUE;
        self->current_width = required_width;
        self->current_height = required_height;

        // Notify Flutter about dimension change
        video_output_notify_texture_update(video_output);
      }
    }
  }

  if (self->name == 0) {
    // First frame not yet available (or the output went away): a 1x1 texture
    // in Flutter's context.
    glGenTextures(1, &self->name);
    self->name_context = eglGetCurrentContext();
    self->name_is_image = FALSE;
    glBindTexture(GL_TEXTURE_2D, self->name);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glBindTexture(GL_TEXTURE_2D, 0);
  }

  *target = GL_TEXTURE_2D;
  *name = self->name;
  *width = self->name_is_image ? self->current_width : 1;
  *height = self->name_is_image ? self->current_height : 1;

  video_output_gl_unlock();
  return TRUE;
}
