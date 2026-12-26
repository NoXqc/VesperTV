// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import com.nox.nox_iptv.RearPolicy.Next
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** V-Musik on a phone's rear screen: which screen, when the page opens, the line of the lyrics (RearMusic.kt). */
class RearMusicTest {
    private val ready = RearState(
        on = true,
        hasScreen = true,
        hasSong = true,
        playing = true,
        showing = false,
        locked = false,
        closedByHand = false,
        front = true,
        sinceStartMs = 60_000,
        refusals = 0,
    )

    @Test
    fun onlyTheSmallScreenOnTheBackOfAXiaomi() {
        // The 17 Pro Max's own answer: display 1, 976 x 596, for presentations.
        assertTrue(RearScreen.isRear("Xiaomi", 1, 0x8, 976, 596))
        assertFalse("the front", RearScreen.isRear("Xiaomi", 0, 0x8, 1200, 2608))
        assertFalse("a TV on the phone", RearScreen.isRear("Xiaomi", 2, 0x8, 1920, 1080))
        assertFalse("a folding phone's outer screen", RearScreen.isRear("Xiaomi", 1, 0x8, 1392, 1208))
        assertFalse("another maker", RearScreen.isRear("samsung", 1, 0x8, 976, 596))
        assertFalse("not for other pages", RearScreen.isRear("Xiaomi", 1, 0, 976, 596))
    }

    @Test
    fun opensWithTheMusicAndOnlyThen() {
        assertEquals(Next.START, RearPolicy.next(ready))
        assertEquals(Next.OFF, RearPolicy.next(ready.copy(on = false)))
        assertEquals(Next.NO_SCREEN, RearPolicy.next(ready.copy(hasScreen = false)))
        assertEquals(Next.NO_SONG, RearPolicy.next(ready.copy(hasSong = false, playing = false)))
        assertEquals(Next.PAUSED, RearPolicy.next(ready.copy(playing = false)))
        assertEquals(Next.SHOWING, RearPolicy.next(ready.copy(showing = true)))
        // The phone refuses every start then: not asked at all, it isn't a refusal.
        assertEquals(Next.LOCKED, RearPolicy.next(ready.copy(locked = true)))
        assertEquals(Next.AWAY, RearPolicy.next(ready.copy(front = false)))
    }

    @Test
    fun neverFightsThePhoneOrTheViewer() {
        assertEquals(Next.TOO_SOON, RearPolicy.next(ready.copy(sinceStartMs = 1_000)))
        assertEquals(Next.REFUSED, RearPolicy.next(ready.copy(refusals = RearPolicy.REFUSALS)))
        assertEquals(Next.CLOSED, RearPolicy.next(ready.copy(closedByHand = true)))
    }

    @Test
    fun sentThereAlsoWorksSwitchedOffPausedAndAfterAClose() {
        val stuck = ready.copy(on = false, playing = false, closedByHand = true, refusals = 9, sinceStartMs = 0)
        assertEquals(Next.START, RearPolicy.next(stuck, asked = true))
        assertEquals(Next.SHOWING, RearPolicy.next(stuck.copy(showing = true), asked = true))
        assertEquals(Next.LOCKED, RearPolicy.next(stuck.copy(locked = true), asked = true))
        assertEquals(Next.NO_SONG, RearPolicy.next(stuck.copy(hasSong = false), asked = true))
    }

    @Test
    fun aLockedPhonesRearScreenGoesDarkByItself() {
        assertTrue("lying on its face, locked by itself", RearPolicy.keepOn(slept = false, locked = true, lit = false))
        assertTrue("unlocked again", RearPolicy.keepOn(slept = true, locked = false, lit = false))
        assertFalse("woken for the next song", RearPolicy.keepOn(slept = true, locked = true, lit = false))
        assertTrue("Keep it lit while music plays", RearPolicy.keepOn(slept = true, locked = true, lit = true))
    }

    @Test
    fun litAgainAfterThePowerButtonOnly() {
        // The owner's phone: the front reports dark about 430 ms after the rear one.
        assertTrue(RearPolicy.together(rearAt = 10_000, frontAt = 10_430))
        assertTrue(RearPolicy.together(rearAt = 10_430, frontAt = 10_000))
        assertFalse("a double tap on it, the front long dark", RearPolicy.together(rearAt = 60_000, frontAt = 10_000))
        assertFalse("the front is on", RearPolicy.together(rearAt = 60_000, frontAt = 0))
        assertFalse("it never slept", RearPolicy.together(rearAt = 0, frontAt = 500))
    }

    @Test
    fun pagesWaitBehindOnlyForALockedPhone() {
        assertEquals(0, RearPolicy.spares(stays = false, lit = false))
        assertEquals(0, RearPolicy.spares(stays = false, lit = true))
        assertEquals(1, RearPolicy.spares(stays = true, lit = false))
        assertEquals(3, RearPolicy.spares(stays = true, lit = true))
    }

    @Test
    fun comesBackWithTheScreenUnlessTheMusicWasLongQuiet() {
        assertTrue(RearPolicy.comesBack(playing = true, quietMs = Long.MAX_VALUE))
        assertTrue(RearPolicy.comesBack(playing = false, quietMs = 60_000))
        assertFalse(RearPolicy.comesBack(playing = false, quietMs = RearPolicy.CLOSED_UNTIL_QUIET_MS))
    }

    /** Android reads these before a page's own code runs: asked for there, a screen that was off stays dark. */
    @Test
    fun everyPageMayLightAScreenThatIsOff() {
        val manifest = File("src/main/AndroidManifest.xml").readText()
        for (page in listOf("RearMusicActivity", "RearMusicPage2", "RearMusicPage3", "RearMusicPage4")) {
            val entry = manifest.substringAfter("android:name=\".$page\"").substringBefore("</activity>")
            assertTrue(page, "android:turnScreenOn=\"true\"" in entry)
            assertTrue(page, "android:showWhenLocked=\"true\"" in entry)
            assertTrue(page, "miui.rear.policy" in entry)
        }
    }

    @Test
    fun theLineBeingSung() {
        val lyrics = RearLyrics.from("a", listOf(1_000, 5_000L, 9_000), listOf("one", "", "three"))!!
        assertEquals("", lyrics.lineAt(0))
        assertEquals("one", lyrics.lineAt(1_000))
        assertEquals("one", lyrics.lineAt(4_999))
        assertEquals("a pause in the song", "", lyrics.lineAt(5_000))
        assertEquals("three", lyrics.lineAt(60_000))
        assertEquals(1_000L, lyrics.nextIn(0))
        assertEquals(4_000L, lyrics.nextIn(5_000))
        assertNull(lyrics.nextIn(9_000))
    }

    @Test
    fun lyricsThatDontAddUpAreNone() {
        assertNull(RearLyrics.from(null, listOf(1), listOf("a")))
        assertNull(RearLyrics.from("a", emptyList(), emptyList()))
        assertNull(RearLyrics.from("a", listOf(1, 2), listOf("a")))
    }
}
