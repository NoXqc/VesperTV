// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.content.SharedPreferences
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class GoalCheckpointSaverTest {
    /** Settings on a storage that answers when [storage] opens. The value in memory is new at once. */
    private class SlowPrefs(private val storage: CountDownLatch = CountDownLatch(0)) : SharedPreferences {
        val values = ConcurrentHashMap<String, String>()
        val waiting = CountDownLatch(1)
        @Volatile var works = true

        override fun getString(key: String, or: String?): String? = values[key] ?: or
        override fun edit() = object : SharedPreferences.Editor {
            private val new = HashMap<String, String>()
            override fun putString(key: String, value: String?) = apply { new[key] = value!! }
            override fun commit(): Boolean {
                values.putAll(new)
                waiting.countDown()
                storage.await()
                return works
            }
            override fun apply() = throw AssertionError("Android waits for it when the app is left")
            override fun putStringSet(key: String, value: MutableSet<String>?) = throw AssertionError()
            override fun putInt(key: String, value: Int) = throw AssertionError()
            override fun putLong(key: String, value: Long) = throw AssertionError()
            override fun putFloat(key: String, value: Float) = throw AssertionError()
            override fun putBoolean(key: String, value: Boolean) = throw AssertionError()
            override fun remove(key: String) = throw AssertionError()
            override fun clear() = throw AssertionError()
        }
        override fun getAll() = throw AssertionError()
        override fun getStringSet(key: String, or: MutableSet<String>?) = throw AssertionError()
        override fun getInt(key: String, or: Int) = throw AssertionError()
        override fun getLong(key: String, or: Long) = throw AssertionError()
        override fun getFloat(key: String, or: Float) = throw AssertionError()
        override fun getBoolean(key: String, or: Boolean) = throw AssertionError()
        override fun contains(key: String) = throw AssertionError()
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    }

    private val disk = Executors.newSingleThreadExecutor()
    /** The main thread's messages, run by the test itself. */
    private val main = LinkedBlockingQueue<Runnable>()
    private val saver = GoalCheckpointSaver(disk, { main.put(it) })
    private fun nextOnMain() = main.poll(5, TimeUnit.SECONDS)!!.run()

    @After fun end() { disk.shutdownNow() }

    @Test(timeout = 10_000) fun theCallerDoesNotWaitForAStorageThatHangs() {
        val storage = CountDownLatch(1)
        val prefs = SlowPrefs(storage)
        var answer: Boolean? = null
        // With commit() on this thread the test would hang here, as the SHIELD did.
        saver.save(prefs, "k", null, "one", { true }) { answer = it }
        assertTrue(prefs.waiting.await(5, TimeUnit.SECONDS))
        assertNull("answered before it is on the storage", main.poll(100, TimeUnit.MILLISECONDS))
        assertEquals("a reader gets the new value meanwhile", "one", prefs.getString("k", null))
        storage.countDown()
        nextOnMain()
        assertEquals(true, answer)
    }

    @Test fun onlyTheExpectedValueIsReplaced() {
        val prefs = SlowPrefs().apply { values["k"] = "from the service" }
        val answers = ArrayList<Boolean>()
        saver.save(prefs, "k", null, "app", { true }) { answers += it }
        saver.save(prefs, "k", "from the service", "app", { true }) { answers += it }
        repeat(2) { nextOnMain() }
        assertEquals(listOf(false, true), answers)
        assertEquals("app", prefs.values["k"])
    }

    @Test(timeout = 10_000) fun twoSavesFromTheSameValueLetOnlyOneThrough() {
        val storage = CountDownLatch(1)
        val prefs = SlowPrefs(storage).apply { values["k"] = "old" }
        val answers = ArrayList<Boolean>()
        saver.save(prefs, "k", "old", "service", { true }) { answers += it }
        saver.save(prefs, "k", "old", "app", { true }) { answers += it }
        storage.countDown()
        repeat(2) { nextOnMain() }
        assertEquals(listOf(true, false), answers)
        assertEquals("service", prefs.values["k"])
    }

    @Test(timeout = 10_000) fun allowedIsAskedWhenItsTurnComes() {
        val storage = CountDownLatch(1)
        val prefs = SlowPrefs(storage)
        val answers = ArrayList<Boolean>()
        val gate = EpisodeWorkGate()
        val lease = gate.acquire()
        saver.save(prefs, "other", null, "x", { true }) { answers += it }
        saver.save(prefs, "k", null, "service", { gate.allowed(lease) }) { answers += it }
        // VesperTV opens while the service's save waits for the storage.
        gate.setVisible(true)
        storage.countDown()
        repeat(2) { nextOnMain() }
        assertEquals(listOf(true, false), answers)
        assertNull(prefs.values["k"])
    }

    @Test fun aFailedSaveSaysSoAndTheNextOneStillRuns() {
        val prefs = SlowPrefs().apply { works = false }
        val answers = ArrayList<Boolean>()
        saver.save(prefs, "k", null, "full", { true }) { answers += it }
        saver.save(prefs, "k2", null, "x", { throw IllegalStateException() }) { answers += it }
        nextOnMain()
        nextOnMain()
        prefs.works = true
        saver.save(prefs, "k3", null, "fine", { true }) { answers += it }
        nextOnMain()
        assertEquals(listOf(false, false, true), answers)
    }
}
