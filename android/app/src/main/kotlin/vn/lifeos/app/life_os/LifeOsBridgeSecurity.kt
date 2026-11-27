package vn.lifeos.app.life_os

import java.io.File
import java.net.URI
import java.util.concurrent.atomic.AtomicLong

/**
 * Pure JVM-testable security & contract validators for LifeOS native bridges (W4 X07.02).
 */
object LifeOsBridgeSecurity {
    private val ALLOWED_WIDGET_KINDS = setOf("voice", "wealth", "group", "safe_spend")
    private val DEBUG_LOCAL_HTTP_HOSTS = setOf("127.0.0.1", "localhost", "10.0.2.2")

    private val bridgeGeneration = AtomicLong(1L)

    @Volatile
    private var activeUserId: String? = null

    @Volatile
    private var explicitlySignedOut: Boolean = false

    fun currentGeneration(): Long = bridgeGeneration.get()

    fun beginSession(userId: String?): Long {
        val cleaned = userId?.trim()?.takeIf { it.isNotEmpty() }
        activeUserId = cleaned
        explicitlySignedOut = false
        return bridgeGeneration.incrementAndGet()
    }

    fun invalidateSession(): Long {
        activeUserId = null
        explicitlySignedOut = true
        return bridgeGeneration.incrementAndGet()
    }

    fun isSessionDeliveryAllowed(capturedGeneration: Long): Boolean {
        if (explicitlySignedOut) return false
        return capturedGeneration == bridgeGeneration.get()
    }

    fun currentActiveUserId(): String? = activeUserId

    fun resetSessionGuardForTest() {
        activeUserId = null
        explicitlySignedOut = false
        bridgeGeneration.set(1L)
    }

    fun resolveSafeCacheExportFile(
        cacheDir: File,
        requestedFileName: String?
    ): File {
        val raw = if (requestedFileName.isNullOrBlank()) {
            "SaoKe_LifeOS.csv"
        } else {
            requestedFileName.trim()
        }
        require(raw.length in 1..160) {
            "INVALID_EXPORT_FILENAME: Ten tep vuot qua do dai cho phep."
        }
        require(!raw.contains('\u0000') && !containsControlChars(raw)) {
            "INVALID_EXPORT_FILENAME: Ten tep chua ky tu dieu khien."
        }
        require(!raw.contains('/') && !raw.contains('\\') && !raw.contains("..") && raw != ".") {
            "INVALID_EXPORT_FILENAME: Ten tep khong duoc phep chua duong dan."
        }

        val canonicalCacheDir = cacheDir.canonicalFile
        val resolved = File(canonicalCacheDir, raw).canonicalFile
        val parent = resolved.parentFile
        require(parent != null && parent == canonicalCacheDir) {
            "INVALID_EXPORT_FILENAME: Duong dan vuot ra ngoai cacheDir."
        }
        return resolved
    }

    fun resolveSafeOtaApkFile(
        cacheDir: File,
        filePath: String?
    ): File? {
        if (filePath.isNullOrBlank()) return null
        val trimmed = filePath.trim()
        if (trimmed.contains('\u0000') || containsControlChars(trimmed)) return null
        if (hasParentTraversalSegment(trimmed)) return null

        val canonicalOtaDir = File(cacheDir, "ota_updates").canonicalFile
        val candidate = File(trimmed).canonicalFile
        if (!candidate.name.endsWith(".apk", ignoreCase = true)) return null
        val parent = candidate.parentFile ?: return null
        if (parent != canonicalOtaDir) return null
        return candidate
    }

    fun isAllowedExternalUrl(
        rawUrl: String?,
        allowDebugLoopbackHttp: Boolean
    ): Boolean {
        if (rawUrl.isNullOrBlank()) return false
        val trimmed = rawUrl.trim()
        if (trimmed.length > 2048 || containsControlChars(trimmed) || trimmed.contains('\u0000')) {
            return false
        }
        if (trimmed.any { it.isWhitespace() }) return false

        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase() ?: return false
        val host = uri.host?.lowercase()?.takeIf { it.isNotBlank() } ?: return false
        return when (scheme) {
            "https" -> true
            "http" -> allowDebugLoopbackHttp && host in DEBUG_LOCAL_HTTP_HOSTS
            else -> false
        }
    }

    fun sanitizeAlarmIntentExtras(
        eventId: String?,
        title: String?,
        subtitle: String?
    ): Map<String, String> {
        val cleanId = sanitizeText(eventId, maxLength = 128)
            .replace("../", "")
            .replace("..\\", "")
            .replace("..", "")
            .replace('/', '_')
            .replace('\\', '_')
            .trimStart('_')
        val cleanTitle = sanitizeText(title, maxLength = 160).ifBlank { "Báo thức LifeOS" }
        val cleanSubtitle = sanitizeText(subtitle, maxLength = 400)
        return mapOf(
            "eventId" to cleanId,
            "title" to cleanTitle,
            "subtitle" to cleanSubtitle
        )
    }

    fun isSafeAlarmEventId(eventId: String?): Boolean {
        if (eventId.isNullOrBlank()) return false
        if (eventId.length > 128) return false
        if (containsControlChars(eventId) || eventId.contains('\u0000')) return false
        if (hasParentTraversalSegment(eventId)) return false
        return true
    }

    fun isValidWidgetKind(widgetKind: String?): Boolean {
        if (widgetKind.isNullOrBlank()) return false
        return widgetKind.trim() in ALLOWED_WIDGET_KINDS
    }

    fun isSafeVaultKey(key: String?): Boolean {
        if (key.isNullOrBlank()) return false
        if (key.length > 256) return false
        if (containsControlChars(key) || key.contains('\u0000')) return false
        if (key.contains('/') || key.contains('\\') || key.contains("..")) return false
        return true
    }

    fun sanitizeText(input: String?, maxLength: Int): String {
        if (input.isNullOrEmpty() || maxLength <= 0) return ""
        val sb = StringBuilder(minOf(input.length, maxLength))
        for (ch in input) {
            if (ch == '\u0000' || (ch.code < 0x20 && ch != ' ')) {
                sb.append(' ')
            } else {
                sb.append(ch)
            }
            if (sb.length >= maxLength) break
        }
        return sb.toString().trim()
    }

    private fun containsControlChars(value: String): Boolean {
        return value.any { it == '\u0000' || (it.code < 0x20) || it.code == 0x7F }
    }

    private fun hasParentTraversalSegment(path: String): Boolean {
        return path.split('/', '\\').any { it == ".." }
    }
}
