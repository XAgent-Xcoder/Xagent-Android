package io.github.ccch1mneyyy.dsh_app.notify

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import org.junit.Assert.*
import org.junit.Test

/**
 * The runRef → conversation mapping that a connected round records so an
 * offline push can rebuild the card without the Server sending a sessionId or
 * title. Driven with a fake SharedPreferences: put / read / advance / remove /
 * account-isolation on sign-out, and that a stale revision never lowers the
 * high-water mark.
 */
class FcmRunRefStoreTest {

    private val prefs = MemoryPrefs()
    private val store = FcmRunRefStore(TestContext(prefs))

    @Test fun putThenReadBack() {
        store.put("r-1", "acc", "relay:mac", "s-1", "改标题", expiresAt = 9_000L, revision = 3L, state = "done", sinceMs = 1_500L)
        val s = store.stored("r-1")
        assertNotNull(s)
        assertEquals("acc", s!!.account)
        assertEquals("relay:mac", s.host)
        assertEquals("s-1", s.sessionId)
        assertEquals("改标题", s.title)
        assertEquals(9_000L, s.expiresAt)
        assertEquals(3L, s.revision)
        assertEquals("done", s.state)
        assertEquals(1_500L, s.sinceMs)
    }

    @Test fun aStaleRevisionDoesNotLowerTheHighWaterMark() {
        store.put("r-1", "acc", "h", "s", "t", 5_000L, 10L, "running", 1_000L)
        store.put("r-1", "acc", "h", "s", "t", 5_000L, 4L, "done", 2_000L)
        assertEquals(10L, store.stored("r-1")!!.revision)
        // The stale put's newer-looking state must not have been recorded.
        assertEquals("running", store.stored("r-1")!!.state)
    }

    @Test fun aNewerRevisionAdvancesIt() {
        store.put("r-1", "acc", "h", "s", "t", 5_000L, 10L, "running", 1_000L)
        store.put("r-1", "acc", "h", "s", "t", 6_000L, 12L, "done", 2_000L)
        assertEquals(12L, store.stored("r-1")!!.revision)
        assertEquals(6_000L, store.stored("r-1")!!.expiresAt)
        assertEquals("done", store.stored("r-1")!!.state)
    }

    @Test fun removeDropsOneMapping() {
        store.put("r-1", "acc", "h", "s", "t", 1L, 1L)
        store.put("r-2", "acc", "h", "s", "t", 1L, 1L)
        store.remove("r-1")
        assertNull(store.stored("r-1"))
        assertNotNull(store.stored("r-2"))
    }

    @Test fun clearAccountRemovesOnlyThatAccountsMappings() {
        store.put("r-a", "acc-a", "h", "s", "t", 1L, 1L)
        store.put("r-b", "acc-b", "h", "s", "t", 1L, 1L)
        store.clearAccount("acc-a")
        assertNull(store.stored("r-a"))
        assertNotNull(store.stored("r-b"))
    }

    @Test fun theSurvivingMappingIsReadableAfterAReopen() {
        store.put("r-1", "acc", "h", "s", "t", 9_000L, 3L)
        store.remove("r-1")
        store.put("r-2", "acc", "h2", "s2", "t2", 4_000L, 1L)
        // A new process reads the same prefs file.
        val reopened = FcmRunRefStore(TestContext(prefs))
        assertNull(reopened.stored("r-1"))
        assertEquals("h2", reopened.stored("r-2")!!.host)
    }

    @Test fun anEmptyStoreReadsAsEmpty() {
        assertTrue(FcmRunRefStore(TestContext(MemoryPrefs())).all().isEmpty())
        assertNull(store.stored("never-written"))
    }

    @Test fun theCurrentAccountIsPersistedAndClearedOnSignOut() {
        assertEquals("", store.account())
        store.setAccount("acc-1")
        assertEquals("acc-1", store.account())
        store.clearAccount("acc-1")
        store.setAccount("")
        assertEquals("", store.account())
        assertTrue(store.all().isEmpty())
    }

    @Test fun latestLiveCardReturnsTheNewestNotExpiredMappingForThisAccount() {
        store.setAccount("acc-1")
        store.put("r-old", "acc-1", "h", "s1", "旧", 5_000L, 2L, "running", 1_000L)
        store.put("r-new", "acc-1", "h", "s2", "新", 9_000L, 5L, "done", 2_000L)
        // A different account's card must not surface.
        store.put("r-other", "acc-2", "h", "s3", "他人", 9_000L, 9L, "done", 2_000L)
        // An expired one must not.
        store.put("r-exp", "acc-1", "h", "s4", "过期", 1_000L, 9L, "done", 2_000L)
        val card = store.latestLiveCard(now = 3_000L)
        assertNotNull(card)
        assertEquals("done", card!!["state"])
        assertEquals("新", card["title"])
        assertEquals("s2", card["sessionId"])
    }

    @Test fun noAccountSignsInMeansNoOfflineCard() {
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 3L, "done", 1L)
        assertNull(store.latestLiveCard(now = 3_000L))
        assertNull(store.latestLiveCard(now = 3_000L))
    }

    @Test fun theWaitingStateIsTranslatedToTheRenderWire() {
        // The store keeps the data wire (waiting_approval); Kind.parse only
        // matches the render wire (waitingApproval). A push that stored
        // waiting_approval must come back as waitingApproval, else fromMap
        // returns null and the offline approval card deletes itself (bug 1).
        store.setAccount("acc-1")
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 3L, "waiting_approval", 1_000L)
        assertEquals("waitingApproval", store.latestLiveCard(now = 3_000L)!!["state"])
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 4L, "waiting_input", 2_000L)
        assertEquals("waitingInput", store.latestLiveCard(now = 3_000L)!!["state"])
    }

    @Test fun nonWaitingStatesPassThroughUnchanged() {
        store.setAccount("acc-1")
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 3L, "stopped", 1_000L)
        assertEquals("stopped", store.latestLiveCard(now = 3_000L)!!["state"])
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 4L, "ended", 2_000L)
        assertEquals("ended", store.latestLiveCard(now = 3_000L)!!["state"])
    }

    @Test fun equalRevisionAdvancesStateWithinARound() {
        // The Host bumps the revision per ROUND, not per state change. One
        // round flows running → waiting_approval → done all at revision N.
        // trackFocus records running while connected, then the approval push
        // (same N) must advance the card's state — not be a no-op, else the
        // offline approval is never rendered.
        store.setAccount("acc-1")
        // `latestLiveCard` returns Map<String, Any?>, so ["state"] is Any? and
        // read as a non-null String before asserting (JUnit 4's three-arg
        // assertEquals takes the message FIRST, not last — a two-arg call is
        // unambiguous and prints expected/actual on failure).
        store.put("r-eq", "acc-1", "h", "s", "t", 9_000L, 7L, "running", 1_000L)
        assertEquals("running", store.latestLiveCard(now = 3_000L)!!["state"] as String)
        // Equal revision: the approval must advance the running card's state
        // (not be a no-op, else the offline approval is never rendered).
        store.put("r-eq", "acc-1", "h", "s", "t", 9_000L, 7L, "waiting_approval", 2_000L)
        assertEquals("waitingApproval", store.latestLiveCard(now = 3_000L)!!["state"] as String)
        // A strictly older revision is still a no-op (the high-water mark).
        store.put("r-eq", "acc-1", "h", "s", "t", 9_000L, 6L, "done", 3_000L)
        assertEquals("waitingApproval", store.latestLiveCard(now = 3_000L)!!["state"] as String)
    }

    @Test fun theOfflineCardSurvivesTheJoinIntoFromMapForAllSevenStates() {
        // The real bug lived at this join: the store handed back the data wire
        // (waiting_approval) but fromMap/Kind.parse only matched the render
        // wire (waitingApproval), so an offline approval push returned null and
        // LiveActivity cancelled the card. Every state the Server pushes must
        // survive store→fromMap and render as the matching Kind.
        store.setAccount("acc-1")
        val expected = listOf(
            "running" to LiveContent.Kind.RUNNING,
            "waiting_approval" to LiveContent.Kind.WAITING_APPROVAL,
            "waiting_input" to LiveContent.Kind.WAITING_INPUT,
            "done" to LiveContent.Kind.DONE,
            "failed" to LiveContent.Kind.FAILED,
            "stopped" to LiveContent.Kind.STOPPED,
            "ended" to LiveContent.Kind.ENDED,
        )
        // Each state uses a strictly increasing revision so the store advances
        // (a put at a STRICTLY lower revision is the no-op high-water check;
        // an equal revision advances the state — see equalRevisionAdvancesState).
        expected.forEachIndexed { i, (data, want) ->
            store.put("r-1", "acc-1", "h", "s", "t", 9_000L, (i + 1).toLong(), data, 1_000L)
            val card = store.latestLiveCard(now = 3_000L)
            assertNotNull("latestLiveCard returned null for $data", card)
            val content = LiveContent.fromMap(card)
            assertNotNull("fromMap returned null for $data (the card would be cancelled)", content)
            assertEquals(want, content!!.kind)
        }
    }

    @Test fun clearSessionDropsAllRecordsForThatPairIncludingTerminal() {
        store.setAccount("acc-1")
        // running on (h, s) → dropped
        store.put("r-run", "acc-1", "h", "s", "t", 9_000L, 1L, "running", 1_000L)
        // done on (h, s) → terminal, also dropped on foreground clear
        store.put("r-done", "acc-1", "h", "s", "t", 9_000L, 2L, "done", 2_000L)
        // running on (h, s2) → different session, stays
        store.put("r-s2", "acc-1", "h", "s2", "t", 9_000L, 3L, "running", 3_000L)
        // running on (h2, s) → different host, stays
        store.put("r-h2", "acc-1", "h2", "s", "t", 9_000L, 4L, "running", 4_000L)

        store.clearSession("h", "s")

        assertNull("running (h,s) should be dropped", store.stored("r-run"))
        assertNull("done (h,s) is terminal but foreground clear drops it too", store.stored("r-done"))
        assertNotNull("running (h,s2) is a different session, should stay", store.stored("r-s2"))
        assertNotNull("running (h2,s) is a different host, should stay", store.stored("r-h2"))
    }

    @Test fun clearSessionDropsWaitingAndTerminalStates() {
        store.setAccount("acc-1")
        store.put("r-wa", "acc-1", "h", "s", "t", 9_000L, 1L, "waiting_approval", 1_000L)
        store.put("r-wi", "acc-1", "h", "s", "t", 9_000L, 2L, "waiting_input", 2_000L)
        store.put("r-stop", "acc-1", "h", "s", "t", 9_000L, 3L, "stopped", 3_000L)

        store.clearSession("h", "s")

        assertNull("waiting_approval should be dropped", store.stored("r-wa"))
        assertNull("waiting_input should be dropped", store.stored("r-wi"))
        assertNull("stopped is terminal but foreground clear drops it too", store.stored("r-stop"))
    }

    @Test fun anEqualRevisionCannotDemoteTheStateRank() {
        // The online trackFocus put and the offline FCM put describe the same
        // round at revision N. A late `running` (rank 0) must not overwrite a
        // `done` (rank 2) or `waiting_approval` (rank 1) already stored for
        // that revision — the same monotonic advance rule decide() enforces
        // on the push side.
        store.setAccount("acc-1")
        store.put("r-d", "acc-1", "h", "s", "t", 9_000L, 5L, "done", 1_000L)
        store.put("r-d", "acc-1", "h", "s", "t", 9_000L, 5L, "running", 2_000L)
        assertEquals("done", store.stored("r-d")!!.state)
        assertEquals("done", store.latestLiveCard(now = 3_000L)!!["state"] as String)
        store.put("r-w", "acc-1", "h", "s", "t", 9_000L, 5L, "waiting_approval", 1_000L)
        store.put("r-w", "acc-1", "h", "s", "t", 9_000L, 5L, "running", 2_000L)
        assertEquals("waitingApproval", store.latestLiveCard(now = 3_000L)!!["state"] as String)
    }

    @Test fun clearSessionNoOpWhenNothingMatches() {
        store.setAccount("acc-1")
        store.put("r-1", "acc-1", "h", "s", "t", 9_000L, 1L, "running", 1_000L)
        store.clearSession("h", "s-other")
        assertNotNull("a different session must not be touched", store.stored("r-1"))
    }

    private class TestContext(private val preferences: SharedPreferences) : ContextWrapper(null) {
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
            assertEquals("dsh_live", name)
            assertEquals(Context.MODE_PRIVATE, mode)
            return preferences
        }
    }

    /** An in-memory SharedPreferences for JVM tests. */
    private class MemoryPrefs : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            map[key] as? MutableSet<String> ?: defValues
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
