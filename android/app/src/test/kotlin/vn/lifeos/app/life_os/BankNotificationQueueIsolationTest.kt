package vn.lifeos.app.life_os

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class BankNotificationQueueIsolationTest {

    private class JvmAesGcmBankQueueCipher : BankQueueFieldCipher {
        private val key: SecretKey = KeyGenerator.getInstance("AES").apply {
            init(256)
        }.generateKey()
        private val random = SecureRandom()
        private val magic = byteArrayOf('L'.code.toByte(), 'O'.code.toByte(), 'S'.code.toByte(), 'V'.code.toByte())

        fun encryptWithRawAad(plaintext: String, rawAad: String): String {
            val iv = ByteArray(12).also { random.nextBytes(it) }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, iv))
            if (rawAad.isNotEmpty()) {
                cipher.updateAAD(rawAad.toByteArray(Charsets.UTF_8))
            }
            val ct = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
            val out = ByteArray(magic.size + 2 + iv.size + ct.size)
            System.arraycopy(magic, 0, out, 0, magic.size)
            out[4] = 1
            out[5] = iv.size.toByte()
            System.arraycopy(iv, 0, out, 6, iv.size)
            System.arraycopy(ct, 0, out, 6 + iv.size, ct.size)
            return Base64.getEncoder().encodeToString(out)
        }

        override fun encrypt(plaintext: String, ownerUid: String): String {
            return encryptWithRawAad(plaintext, BankSignalQueuePolicy.aadForOwner(ownerUid))
        }

        override fun decrypt(stored: String, ownerUid: String): String {
            val cleanOwner = ownerUid.trim()
            if (stored.isEmpty() || cleanOwner.isEmpty()) return ""
            val decoded = try {
                Base64.getDecoder().decode(stored)
            } catch (_: Exception) {
                return ""
            }
            if (decoded.size < magic.size + 2 + 12 + 16) return ""
            for (i in magic.indices) {
                if (decoded[i] != magic[i]) return ""
            }
            val ivLen = decoded[5].toInt() and 0xFF
            if (ivLen != 12) return ""
            val iv = decoded.copyOfRange(6, 6 + ivLen)
            val ct = decoded.copyOfRange(6 + ivLen, decoded.size)
            return try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
                cipher.updateAAD(BankSignalQueuePolicy.aadForOwner(cleanOwner).toByteArray(Charsets.UTF_8))
                String(cipher.doFinal(ct), Charsets.UTF_8)
            } catch (_: Exception) {
                ""
            }
        }
    }

    @Test
    fun aadForOwner_enforcesNamespaceAndRejectsBlankUid() {
        assertEquals("lifeos_bank_queue_v2_user_alpha", BankSignalQueuePolicy.aadForOwner("user_alpha"))
        assertEquals("lifeos_bank_queue_v2_user_beta", LifeOsBankSignalQueueDb.aadForOwner(" user_beta "))
        assertEquals("bank_queue", BankSignalQueuePolicy.LEGACY_QUEUE_AAD)

        for (bad in listOf("", "   ", "\t\n")) {
            try {
                BankSignalQueuePolicy.aadForOwner(bad)
                fail("Expected IllegalArgumentException for blank ownerUid")
            } catch (_: IllegalArgumentException) {
                // expected
            }
        }
    }

    @Test
    fun aesGcmCipher_blocksCrossUserAndLegacyAadDecryptionFailClosed() {
        val cipher = JvmAesGcmBankQueueCipher()
        val encryptedForA = cipher.encrypt("TK 0071***6868 +500.000VND", "user_a")
        val legacyEncrypted = cipher.encryptWithRawAad(
            "TK 0071***6868 +900.000VND",
            BankSignalQueuePolicy.LEGACY_QUEUE_AAD
        )

        assertEquals("TK 0071***6868 +500.000VND", cipher.decrypt(encryptedForA, "user_a"))
        // User B MUST NOT decrypt User A's row or legacy unowned row
        assertEquals("", cipher.decrypt(encryptedForA, "user_b"))
        assertEquals("", cipher.decrypt(legacyEncrypted, "user_a"))
        assertEquals("", cipher.decrypt(legacyEncrypted, "user_b"))
    }

    @Test
    fun v1ToV2Upgrade_quarantinesUnownedLegacyRowsAndNeverDeliversToAnyUser() {
        val cipher = JvmAesGcmBankQueueCipher()
        var nowMs = 1_764_000_000_000L
        val engine = BankSignalQueueEngine(cipher = cipher, clockMs = { nowMs })

        engine.initializeAsLegacyV1ForTest()
        assertEquals(1, engine.schemaVersion)
        assertFalse(engine.hasColumn("owner_uid"))
        assertFalse(engine.hasColumn("session_generation"))
        assertFalse(engine.hasColumn("consent_version"))

        engine.seedLegacyV1RowForTest(
            notificationKey = "legacy_v1_unowned_1",
            packageName = "com.VCB",
            titleCiphertext = cipher.encryptWithRawAad("VCB", BankSignalQueuePolicy.LEGACY_QUEUE_AAD),
            bodyCiphertext = cipher.encryptWithRawAad("+1.000.000VND", BankSignalQueuePolicy.LEGACY_QUEUE_AAD),
            postedAtMs = nowMs - 60_000L
        )

        val quarantined = engine.upgradeFromV1ToV2()
        assertEquals(1, quarantined)
        assertEquals(2, engine.schemaVersion)
        assertTrue(engine.hasColumn("owner_uid"))
        assertTrue(engine.hasColumn("session_generation"))
        assertTrue(engine.hasColumn("consent_version"))
        assertEquals(
            BankSignalQueuePolicy.STATE_QUARANTINED_LEGACY,
            engine.inspectRecord("legacy_v1_unowned_1")?.state
        )

        // Draining as any user (or blank user) MUST NEVER return quarantined legacy row!
        assertTrue(engine.drainQueued("user_b").isEmpty())
        assertTrue(engine.drainQueued("user_a").isEmpty())
        assertTrue(engine.drainQueued("").isEmpty())
        assertTrue(engine.drainQueued(null).isEmpty())

        // Even if another unowned row somehow exists with state='received', drainQueued quarantines & drops it
        engine.seedLegacyV1RowForTest(
            notificationKey = "legacy_sneaky_2",
            packageName = "com.VCB",
            titleCiphertext = cipher.encryptWithRawAad("VCB", BankSignalQueuePolicy.LEGACY_QUEUE_AAD),
            bodyCiphertext = cipher.encryptWithRawAad("+200.000VND", BankSignalQueuePolicy.LEGACY_QUEUE_AAD),
            postedAtMs = nowMs
        )
        assertTrue(engine.drainQueued("user_b").isEmpty())
        assertEquals(
            BankSignalQueuePolicy.STATE_QUARANTINED_LEGACY,
            engine.inspectRecord("legacy_sneaky_2")?.state
        )
    }

    @Test
    fun multiAccountSwitchIsolation_aToBToA_enforcesDrainAckAndClearScoping() {
        val cipher = JvmAesGcmBankQueueCipher()
        var nowMs = 1_764_000_100_000L
        val engine = BankSignalQueueEngine(cipher = cipher, clockMs = { nowMs })

        // Unowned enqueue MUST be rejected fail-closed
        assertFalse(
            engine.enqueueReceived(
                notificationKey = "k_blank",
                packageName = "com.VCB",
                title = "VCB",
                body = "+10.000VND",
                postedAtEpochMs = nowMs,
                ownerUid = ""
            )
        )
        assertEquals(0, engine.totalRowCount())

        // User A captures 2 signals
        assertTrue(
            engine.enqueueReceived(
                notificationKey = "k_a_1",
                packageName = "com.VCB",
                title = "VCB Digibank",
                body = "+250.000VND",
                postedAtEpochMs = nowMs,
                ownerUid = "user_a",
                sessionGeneration = 2L,
                consentVersion = 3L
            )
        )
        assertTrue(
            engine.enqueueReceived(
                notificationKey = "k_a_2",
                packageName = "com.VCB",
                title = "VCB Digibank",
                body = "-50.000VND",
                postedAtEpochMs = nowMs + 1000L,
                ownerUid = "user_a",
                sessionGeneration = 2L,
                consentVersion = 3L
            )
        )

        // Switch to User B: User B cannot drain or ACK User A's rows!
        assertTrue(engine.drainQueued("user_b").isEmpty())
        assertEquals(0, engine.ackDelivered(listOf("k_a_1", "k_a_2"), "user_b"))
        assertNotNull(engine.inspectRecord("k_a_1"))
        assertNotNull(engine.inspectRecord("k_a_2"))

        // User B receives their own signal
        assertTrue(
            engine.enqueueReceived(
                notificationKey = "k_b_1",
                packageName = "com.mbmobile",
                title = "MB Bank",
                body = "+750.000VND",
                postedAtEpochMs = nowMs + 2000L,
                ownerUid = "user_b",
                sessionGeneration = 3L,
                consentVersion = 1L
            )
        )
        val drainedB = engine.drainQueued("user_b")
        assertEquals(1, drainedB.size)
        assertEquals("k_b_1", drainedB.single()["notificationKey"])
        assertEquals("user_b", drainedB.single()["ownerUid"])
        assertEquals(3L, drainedB.single()["sessionGeneration"])
        assertEquals(1L, drainedB.single()["consentVersion"])
        assertEquals("+750.000VND", drainedB.single()["body"])

        // Switch back to User A: User A drains ONLY User A's rows
        val drainedA = engine.drainQueued("user_a")
        assertEquals(2, drainedA.size)
        assertEquals(listOf("k_a_1", "k_a_2"), drainedA.map { it["notificationKey"] })
        assertEquals(1, engine.ackDelivered(listOf("k_a_1"), "user_a"))

        // Scoped clearAll("user_a") removes remaining user_a row without touching user_b!
        assertEquals(1, engine.clearAll("user_a"))
        assertEquals(1, engine.totalRowCount())
        assertNotNull(engine.inspectRecord("k_b_1"))

        // Unscoped clearAll() (sign-out) wipes the entire queue cleanly
        assertEquals(1, engine.clearAll())
        assertEquals(0, engine.totalRowCount())
    }

    @Test
    fun listenerCapturePolicyAndDbContract_enforceFailClosedGateAndV2Methods() {
        val allowlist = setOf("com.VCB", "com.mbmobile")

        // Disabled consent -> blocked
        assertFalse(BankSignalQueuePolicy.shouldCaptureNotification(false, "user_a", "com.VCB", allowlist))
        // Empty / null activeOwnerUid -> blocked
        assertFalse(BankSignalQueuePolicy.shouldCaptureNotification(true, null, "com.VCB", allowlist))
        assertFalse(BankSignalQueuePolicy.shouldCaptureNotification(true, "", "com.VCB", allowlist))
        assertFalse(BankSignalQueuePolicy.shouldCaptureNotification(true, "   ", "com.VCB", allowlist))
        // Blocked SMS package -> blocked even if somehow allowlisted
        assertFalse(
            BankSignalQueuePolicy.shouldCaptureNotification(
                true,
                "user_a",
                "com.google.android.apps.messaging",
                setOf("com.google.android.apps.messaging")
            )
        )
        // Non-allowlisted package -> blocked
        assertFalse(BankSignalQueuePolicy.shouldCaptureNotification(true, "user_a", "com.evil.app", allowlist))
        // Valid active user + enabled consent + allowlisted package -> allowed
        assertTrue(BankSignalQueuePolicy.shouldCaptureNotification(true, "user_a", "com.VCB", allowlist))

        // Distinct notification keys across users for identical OS sbnKey/postTime/hash
        val keyA = BankSignalQueuePolicy.buildScopedNotificationKey("user_a", "0|com.VCB|1", "com.VCB", 123456L, 999)
        val keyB = BankSignalQueuePolicy.buildScopedNotificationKey("user_b", "0|com.VCB|1", "com.VCB", 123456L, 999)
        assertNotEquals(keyA, keyB)
        assertTrue(keyA.length <= 250)
        assertTrue(keyB.length <= 250)

        // Verify LifeOsBankSignalQueueDb & BankNotificationListenerService API contract via reflection
        assertEquals(2, BankSignalQueuePolicy.DB_VERSION)
        assertEquals("active_owner_uid", BankNotificationListenerService.KEY_OWNER_UID)
        assertEquals("active_session_generation", BankNotificationListenerService.KEY_SESSION_GENERATION)
        assertEquals("active_consent_version", BankNotificationListenerService.KEY_CONSENT_VERSION)

        val dbClass = LifeOsBankSignalQueueDb::class.java
        assertNotNull(dbClass.getDeclaredMethod("quarantineUnownedLegacyRows"))
        assertNotNull(dbClass.getDeclaredMethod("drainQueued", String::class.java, Int::class.javaPrimitiveType))
        assertNotNull(dbClass.getDeclaredMethod("ackDelivered", List::class.java, String::class.java))
        assertNotNull(dbClass.getDeclaredMethod("clearAll"))
        assertNotNull(dbClass.getDeclaredMethod("clearAll", String::class.java))
        assertNotNull(
            dbClass.getDeclaredMethod(
                "enqueueReceived",
                String::class.java,
                String::class.java,
                String::class.java,
                String::class.java,
                Long::class.javaPrimitiveType,
                String::class.java,
                Long::class.javaPrimitiveType,
                Long::class.javaPrimitiveType
            )
        )
    }
}
