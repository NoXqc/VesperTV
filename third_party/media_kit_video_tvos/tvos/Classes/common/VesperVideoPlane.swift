// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// VesperTV addition (not part of media_kit_video): the native video plane.

import QuartzCore
import UIKit

/// A CAMetalLayer that ignores the 1x1 drawable size MoltenVK sets for a
/// moment while it builds its swapchain (a black flicker otherwise; mpv
/// PR #13651, MPVKit's demo `MetalLayer.swift`, NuvioTVOS `MPVMetalLayer`).
final class VesperMetalLayer: CAMetalLayer {
  override var drawableSize: CGSize {
    get { super.drawableSize }
    set {
      if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
        super.drawableSize = newValue
      }
    }
  }
}

/// Apple TV: the full-screen picture drawn by mpv itself (`vo=gpu-next`,
/// Vulkan through MoltenVK) into this Metal layer, which sits *behind* the
/// transparent Flutter view, instead of a Flutter texture. mpv presents
/// each frame in step with the screen, at the screen's resolution, and 10-bit
/// HDR stays 10-bit: the texture path judders at 1080p60, softens the
/// picture (two bilinear scales) and drops 4K60 HDR frames (owner's box
/// test, 2026-11-28; NuvioTVOS and MPVKit's tvOS demo draw this way).
///
/// Dart (lib/services/apple_tv_video_plane.dart) asks for the layer
/// (`VesperPlane.Show`), sets mpv's `wid` to it and switches `vo`;
/// `VesperPlane.Hide` when the texture takes over again.
final class VesperVideoPlane {
  static let shared = VesperVideoPlane()

  private var plane: UIView?
  private let layer = VesperMetalLayer()
  private var lastDrawable = CGSize.zero

  private static func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }

  /// The layer's address for mpv's `wid`, with the plane shown full screen
  /// behind the Flutter view; nil when there is no window yet.
  func show() -> Int64? {
    guard let window = VesperVideoPlane.keyWindow(),
      let root = window.rootViewController,
      let flutterView = root.view
    else { return nil }
    // The Flutter view lets the plane show through where Flutter paints
    // nothing (the full-screen player's video area). FlutterViewController's
    // own switch when the engine has it, else the view and its layer.
    let opaqueSetter = NSSelectorFromString("setViewOpaque:")
    if root.responds(to: opaqueSetter) {
      root.setValue(false, forKey: "viewOpaque")
    }
    flutterView.isOpaque = false
    flutterView.layer.isOpaque = false
    flutterView.backgroundColor = .clear
    window.backgroundColor = .black

    if plane == nil {
      let view = UIView(frame: window.bounds)
      view.backgroundColor = .black
      view.isUserInteractionEnabled = false
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.layer.masksToBounds = true
      // mpv does the letterboxing / cropping (keepaspect, panscan,
      // video-zoom); the layer only stretches its drawable to its frame.
      layer.contentsGravity = .resize
      layer.framebufferOnly = true
      layer.backgroundColor = UIColor.black.cgColor
      view.layer.addSublayer(layer)
      plane = view
    }
    guard let view = plane else { return nil }
    // Behind every other view of the window (the Flutter view may sit in a
    // container view rather than straight in the window).
    if view.superview !== window || window.subviews.first !== view {
      view.removeFromSuperview()
      window.insertSubview(view, at: 0)
    }
    view.frame = window.bounds
    layout(view.bounds.size)
    view.isHidden = false
    return Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
  }

  /// The texture shows the picture again (the guide's preview).
  func hide() {
    plane?.isHidden = true
  }

  /// The drawable at the screen's real pixels (4K on a 4K TV).
  private func layout(_ size: CGSize) {
    guard size.width > 1, size.height > 1 else { return }
    let scale = UIScreen.main.nativeScale
    let drawable = CGSize(
      width: (size.width * scale).rounded(.toNearestOrAwayFromZero),
      height: (size.height * scale).rounded(.toNearestOrAwayFromZero))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.contentsScale = scale
    layer.frame = CGRect(origin: .zero, size: size)
    if drawable != lastDrawable {
      layer.drawableSize = drawable
      lastDrawable = drawable
    }
    CATransaction.commit()
  }

  /// Send log: what the plane is (Dart logs it).
  func describe() -> String {
    let d = layer.drawableSize
    let flutterLayer = VesperVideoPlane.keyWindow()?.rootViewController?.view.layer
    let opaque = flutterLayer.map { $0.isOpaque ? "opaque" : "clear" } ?? "none"
    return "drawable \(Int(d.width))x\(Int(d.height)) scale \(layer.contentsScale), "
      + "Flutter view \(opaque)"
  }
}
