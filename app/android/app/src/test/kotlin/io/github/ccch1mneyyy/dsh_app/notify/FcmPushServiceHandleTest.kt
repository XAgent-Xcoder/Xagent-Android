package io.github.ccch1mneyyy.dsh_app.notify

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import org.junit.Assert.*
import org.junit.Test

/**
 * FcmPushService.handle — the push decision plus the store write, driven with
 * a fake SharedPreferences and no notification runtime. An accepted push
 * advances the store to the payload's state; a stale / expired / foreign-account
 * / never-tracked push leaves the store untouched (so a later, correct push
 * can still advance it).
 */
class FcmPushServiceHandleTest {

    private val prefs = MemoryPrefs()
    private val store = FcmRunRefStore(TestContext(prefs))
    private val service = FcmPushService()

    private fun payload(
        runRef: String? = "r-1",
        revision: String? = "5",
        expiresAt: String? = "1999",
        state: String? = "done",
        sinceMs: String? = null,
        alert: String? = "1",
    ) = mapOf<String, String?>(
        "v" to "1", "hostDeviceId" to "d-9", "runRef" to runRef, "revision" to revision,
        "state" to state, "source" to "dsh", "occurredAt" to "1500", "sinceMs" to sinceMs,
        "expiresAt" to expiresAt, "alert" to alert,
    )

    @Test fun anAcceptedPushWritesTheStoreToThePayloadsState() {
        store.put("r-1", "acc", "relay:mac", "s-1", "改标题", 2_000L, 4L, "running", 1_000L)
        store.setAccount("acc")
        val verdict = service.handle(TestContext(prefs), payload(state = "done"), store, "acc", now = 1_000L)
        assertTrue(verdict is FcmPushDecision.Verdict.Accept)
        assertEquals("done", store.stored("r-1")!!.state)
        assertEquals("relay:mac", store.stored("r-1")!!.host)
        assertEquals(5L, store.stored("r-1")!!.revision)
    }

    @Test fun aStalePushLeavesTheStoreUntouched() {
        store.put("r-1", "acc", "relay:mac", "s-1", "改标题", 2_000L, 9L, "running", 1_000L)
        service.handle(TestContext(prefs), payload(revision = "3"), store, "acc", now = 1_000L)
        // The newer stored state must survive the stale redelivery.
        assertEquals("running", store.stored("r-1")!!.state)
        assertEquals(9L, store.stored("r-1")!!.revision)
    }

    @Test fun anExpiredPushLeavesTheStoreUntouched() {
        store.put("r-1", "acc", "h", "s", "t", 500L, 4L, "running", 1L)
        service.handle(TestContext(prefs), payload(expiresAt = "400"), store, "acc", now = 1_000L)
        assertEquals("running", store.stored("r-1")!!.state)
    }

    @Test fun aForeignAccountPushLeavesTheStoreUntouched() {
        store.put("r-1", "acc-a", "h", "s", "t", 2_000L, 4L, "running", 1L)
        service.handle(TestContext(prefs), payload(), store, "acc-b", now = 1_000L)
        assertEquals("acc-a", store.stored("r-1")!!.account)
        assertEquals("running", store.stored("r-1")!!.state)
    }

    @Test fun aNeverTrackedRunRefLeavesTheStoreUntouched() {
        val verdict = service.handle(TestContext(prefs), payload(runRef = "ghost"), store, "acc", now = 1_000L)
        assertEquals(FcmPushDecision.Verdict.UnknownRunRef("ghost"), verdict)
        assertNull(store.stored("ghost"))
    }

    @Test fun aMalformedPushReturnsMalformedAndWritesNothing() {
        val verdict = service.handle(TestContext(prefs), payload(runRef = null), store, "acc", now = 1_000L)
        assertTrue(verdict is FcmPushDecision.Verdict.Malformed)
        assertTrue(store.all().isEmpty())
    }

    @Test fun aStoppedPushWritesTheTerminalStateNotADrop() {
        // The computer's stop and the result-unknown end are real states a push
        // carries; they must land in the store, not be dropped as malformed —
        // dropping them leaves the card stuck on "running" after a stop.
        store.put("r-1", "acc", "h", "s", "t", 2_000L, 4L, "running", 1_000L)
        store.setAccount("acc")
        service.handle(TestContext(prefs), payload(state = "stopped"), store, "acc", now = 1_000L)
        assertEquals("stopped", store.stored("r-1")!!.state)
        // A newer revision's "ended" push must also land, not be dropped.
        store.put("r-1", "acc", "h", "s", "t", 3_000L, 5L, "running", 1_000L)
        service.handle(TestContext(prefs), payload(state = "ended", revision = "9"), store, "acc", now = 1_000L)
        assertEquals("ended", store.stored("r-1")!!.state)
    }

    private class TestContext(private val preferences: SharedPreferences) : ContextWrapper(null) {
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences = preferences
    }

    private class MemoryPrefs : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? = map[key] as? MutableSet<String> ?: defValues
        override fun getInt(key: String, defValue: Int): Int = map[key] as? Int ?: defValue
        override fun getLong(key: String, defValue: Long): Long = map[key] as? Long ?: defValue
        override fun getFloat(key: String, defValue: Float): Float = map[key] as? Float ?: defValue
        override fun getBoolean(key: String, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
        override fun contains(key: String): Boolean = map.containsKey(key)
        override fun edit(): SharedPreferences.Editor = Editor()
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        private inner class Editor : SharedPreferences.Editor {
            override fun putString(key: String?, value: String?) = apply { map[key!!] = value }
            override fun putStringSet(key: String?, values: MutableSet<String>?) = apply { map[key!!] = values }
            override fun putInt(key: String?, value: Int) = apply { map[key!!] = value }
            override fun putLong(key: String?, value: Long) = apply { map[key!!] = value }
            override fun putFloat(key: String?, value: Float) = apply { map[key!!] = value }
            override fun putBoolean(key: String?, value: Boolean) = apply { map[key!!] = value }
            override fun remove(key: String?) = apply { map.remove(key) }
            override fun clear() = apply { map.clear() }
            override fun commit(): Boolean = true
            override fun apply() {}
        }
    }
}
