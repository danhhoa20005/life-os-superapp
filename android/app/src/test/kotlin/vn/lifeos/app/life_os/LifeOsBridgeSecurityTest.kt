package vn.lifeos.app.life_os

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

class LifeOsBridgeSecurityTest {

    private lateinit var tempCacheDir: File

    @Before
    fun setUp() {
        LifeOsBridgeSecurity.resetSessionGuardForTest()
        tempCacheDir = Files.createTempDirectory("lifeos_bridge_sec_test").toFile()
    }

    @Test
    fun `resolveSafeCacheExportFile rejects traversal separators and null bytes`() {
        val valid = LifeOsBridgeSecurity.resolveSafeCacheExportFile(
            tempCacheDir,
            "SaoKe_LifeOS_2026.csv"
        )
        assertEquals(File(tempCacheDir.canonicalFile, "SaoKe_LifeOS_2026.csv"), valid)

        val invalidNames = listOf(
            "../secret.xml",
            "..\\secret.xml",
            "sub/file.csv",
            "sub\\file.csv",
            ".",
            "..",
            "bad\u0000.csv",
            "bad\nline.csv"
        )
        for (name in invalidNames) {
            var failed = false
            try {
                LifeOsBridgeSecurity.resolveSafeCacheExportFile(tempCacheDir, name)
            } catch (_: IllegalArgumentException) {
                failed = true
            }
            assertTrue("Expected traversal/bad filename to be rejected: $name", failed)
        }
    }

    @Test
    fun `resolveSafeOtaApkFile enforces canonical containment inside ota_updates dir`() {
        val otaDir = File(tempCacheDir, "ota_updates").apply { mkdirs() }
        val validApk = File(otaDir, "life-os-3.27.4.apk")
        assertNotNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, validApk.absolutePath))

        val outsideCache = File(tempCacheDir, "evil.apk")
        assertNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, outsideCache.absolutePath))

        val traversed = File(otaDir, "../evil.apk").absolutePath
        assertNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, traversed))

        val wrongExt = File(otaDir, "payload.bin").absolutePath
        assertNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, wrongExt))

        assertNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, ""))
        assertNull(LifeOsBridgeSecurity.resolveSafeOtaApkFile(tempCacheDir, "   "))
    }

    @Test
    fun `isAllowedExternalUrl restricts schemes and debug loopback`() {
        assertTrue(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "https://github.com/LifeOS/releases/tag/v3.27.4",
                allowDebugLoopbackHttp = false
            )
        )
        assertFalse(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "http://example.com/ota.apk",
                allowDebugLoopbackHttp = false
            )
        )
        assertFalse(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "http://127.0.0.1:8080/test",
                allowDebugLoopbackHttp = false
            )
        )
        assertTrue(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "http://127.0.0.1:8080/test",
                allowDebugLoopbackHttp = true
            )
        )
        assertFalse(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "http://192.168.1.29:8080/test",
                allowDebugLoopbackHttp = true
            )
        )
        assertFalse(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "file:///data/user/0/vn.lifeos.app.life_os/files/secret",
                allowDebugLoopbackHttp = true
            )
        )
        assertFalse(
            LifeOsBridgeSecurity.isAllowedExternalUrl(
                "intent://scan/#Intent;end",
                allowDebugLoopbackHttp = true
            )
        )
    }

    @Test
    fun `session generation guard blocks stale callbacks after logout and user switch`() {
        val gen1 = LifeOsBridgeSecurity.beginSession("user_alpha")
        assertEquals("user_alpha", LifeOsBridgeSecurity.currentActiveUserId())
        assertTrue(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen1))

        val gen2 = LifeOsBridgeSecurity.invalidateSession()
        assertNull(LifeOsBridgeSecurity.currentActiveUserId())
        assertFalse(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen1))
        assertFalse(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen2))

        val gen3 = LifeOsBridgeSecurity.beginSession("user_beta")
        assertEquals("user_beta", LifeOsBridgeSecurity.currentActiveUserId())
        assertFalse(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen1))
        assertFalse(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen2))
        assertTrue(LifeOsBridgeSecurity.isSessionDeliveryAllowed(gen3))
    }

    @Test
    fun `sanitizeAlarmIntentExtras strips control chars and bounds sizes`() {
        val payload = LifeOsBridgeSecurity.sanitizeAlarmIntentExtras(
            eventId = "../evt_01\n",
            title = "Nhac\u0000lich\r\n",
            subtitle = "a".repeat(500)
        )
        assertEquals("evt_01", payload["eventId"])
        assertEquals("Nhac lich", payload["title"])
        assertEquals(400, payload["subtitle"]?.length)
    }

    @Test
    fun `widget kind and vault key validators enforce strict allowlists`() {
        assertTrue(LifeOsBridgeSecurity.isValidWidgetKind("voice"))
        assertTrue(LifeOsBridgeSecurity.isValidWidgetKind("wealth"))
        assertTrue(LifeOsBridgeSecurity.isValidWidgetKind("group"))
        assertTrue(LifeOsBridgeSecurity.isValidWidgetKind("safe_spend"))
        assertFalse(LifeOsBridgeSecurity.isValidWidgetKind("unknown_widget"))
        assertFalse(LifeOsBridgeSecurity.isValidWidgetKind(""))

        assertTrue(LifeOsBridgeSecurity.isSafeVaultKey("__lifeos_u__uid1__pin_hash"))
        assertFalse(LifeOsBridgeSecurity.isSafeVaultKey("../pin_hash"))
        assertFalse(LifeOsBridgeSecurity.isSafeVaultKey("a/b"))
        assertFalse(LifeOsBridgeSecurity.isSafeVaultKey("   "))
    }
}
