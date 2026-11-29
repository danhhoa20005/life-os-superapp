package vn.lifeos.app.life_os

import android.app.Notification
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import io.flutter.plugin.common.EventChannel
import java.security.MessageDigest

/**
 * Pure JVM-testable policy, AAD derivation, and v2 UID-isolated queue engine (`PRIV-003`).
 */
object BankSignalQueuePolicy {
    const val DB_NAME = "lifeos_bank_signal_queue.db"
    const val DB_VERSION = 2
    const val TABLE_QUEUE = "bank_signal_queue"
    const val MAX_QUEUE_ROWS = 1000
    const val MAX_ATTEMPTS = 5
    const val STALE_PROCESSING_TIMEOUT_MS = 30_000L
    const val RETENTION_TTL_MS = 7L * 24L * 3600_000L
    const val LEGACY_QUEUE_AAD = "bank_queue"
    const val STATE_RECEIVED = "received"
    const val STATE_PROCESSING = "processing"
    const val STATE_ACKNOWLEDGED = "acknowledged"
    const val STATE_QUARANTINED_LEGACY = "quarantined_legacy"

    fun aadForOwner(ownerUid: String): String {
        val cleanUid = ownerUid.trim()
        require(cleanUid.isNotEmpty()) {
            "ownerUid must not be empty for bank signal queue AAD."
        }
        return "lifeos_bank_queue_v2_$cleanUid"
    }

    fun shouldCaptureNotification(
        consentEnabled: Boolean,
        activeOwnerUid: String?,
        packageName: String?,
        allowedPackages: Set<String>
    ): Boolean {
        if (!consentEnabled) return false
        val cleanOwner = activeOwnerUid?.trim().orEmpty()
        if (cleanOwner.isEmpty()) return false
        val cleanPkg = packageName?.trim().orEmpty()
        if (cleanPkg.isEmpty()) return false
        if (BankNotificationListenerService.isBlockedSmsPackage(cleanPkg)) return false
        return allowedPackages.any { it.trim().equals(cleanPkg, ignoreCase = false) }
    }

    fun buildScopedNotificationKey(
        ownerUid: String,
        sbnKey: String?,
        packageName: String,
        postTimeMs: Long,
        contentHash: Int
    ): String {
        val cleanOwner = ownerUid.trim()
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(cleanOwner.toByteArray(Charsets.UTF_8))
            .take(6)
            .joinToString("") { "%02x".format(it) }
        val rawBase = "${sbnKey ?: packageName}_${postTimeMs}_$contentHash"
        val scoped = "u${digest}_$rawBase"
        return if (scoped.length <= 250) scoped else scoped.substring(0, 250)
    }
}

interface BankQueueFieldCipher {
    fun encrypt(plaintext: String, ownerUid: String): String
    fun decrypt(stored: String, ownerUid: String): String
}

data class BankSignalQueueRecord(
    val notificationKey: String,
    val packageName: String,
    val titleCiphertext: String,
    val bodyCiphertext: String,
    val postedAtMs: Long,
    var state: String,
    var attemptCount: Int,
    var lastAttemptMs: Long,
    val createdAtMs: Long,
    val ownerUid: String,
    val sessionGeneration: Long,
    val consentVersion: Long
)

/**
 * Pure JVM-testable v1->v2 migration & UID-isolated queue state machine matching [LifeOsBankSignalQueueDb].
 */
class BankSignalQueueEngine(
    private val cipher: BankQueueFieldCipher,
    private val clockMs: () -> Long = System::currentTimeMillis
) {
    private val rows = linkedMapOf<String, BankSignalQueueRecord>()
    private val columns = linkedSetOf(
        "notification_key",
        "package_name",
        "title",
        "body",
        "posted_at_ms",
        "state",
        "attempt_count",
        "last_attempt_ms",
        "created_at_ms",
        "owner_uid",
        "session_generation",
        "consent_version"
    )
    var schemaVersion: Int = BankSignalQueuePolicy.DB_VERSION
        private set

    fun initializeAsLegacyV1ForTest() {
        rows.clear()
        columns.clear()
        columns.addAll(
            listOf(
                "notification_key",
                "package_name",
                "title",
                "body",
                "posted_at_ms",
                "state",
                "attempt_count",
                "last_attempt_ms",
                "created_at_ms"
            )
        )
        schemaVersion = 1
    }

    fun seedLegacyV1RowForTest(
        notificationKey: String,
        packageName: String,
        titleCiphertext: String,
        bodyCiphertext: String,
        postedAtMs: Long,
        createdAtMs: Long = postedAtMs
    ) {
        rows[notificationKey] = BankSignalQueueRecord(
            notificationKey = notificationKey,
            packageName = packageName,
            titleCiphertext = titleCiphertext,
            bodyCiphertext = bodyCiphertext,
            postedAtMs = postedAtMs,
            state = BankSignalQueuePolicy.STATE_RECEIVED,
            attemptCount = 0,
            lastAttemptMs = 0L,
            createdAtMs = createdAtMs,
            ownerUid = "",
            sessionGeneration = 0L,
            consentVersion = 0L
        )
    }

    fun upgradeFromV1ToV2(): Int {
        if (schemaVersion >= 2) return 0
        columns.add("owner_uid")
        columns.add("session_generation")
        columns.add("consent_version")
        schemaVersion = 2
        return quarantineUnownedLegacyRows()
    }

    fun hasColumn(name: String): Boolean = columns.contains(name)

    fun quarantineUnownedLegacyRows(): Int {
        var count = 0
        for (row in rows.values) {
            if (row.ownerUid.trim().isEmpty() &&
                row.state != BankSignalQueuePolicy.STATE_QUARANTINED_LEGACY
            ) {
                row.state = BankSignalQueuePolicy.STATE_QUARANTINED_LEGACY
                count += 1
            }
        }
        return count
    }

    fun enqueueReceived(
        notificationKey: String,
        packageName: String,
        title: String,
        body: String,
        postedAtEpochMs: Long,
        ownerUid: String,
        sessionGeneration: Long = 0L,
        consentVersion: Long = 0L
    ): Boolean {
        val cleanOwner = ownerUid.trim()
        if (notificationKey.isBlank() || packageName.isBlank() || cleanOwner.isEmpty()) {
            return false
        }
        if (rows.containsKey(notificationKey)) {
            return false
        }
        val now = clockMs()
        rows[notificationKey] = BankSignalQueueRecord(
            notificationKey = notificationKey,
            packageName = packageName,
            titleCiphertext = cipher.encrypt(title, cleanOwner),
            bodyCiphertext = cipher.encrypt(body, cleanOwner),
            postedAtMs = postedAtEpochMs,
            state = BankSignalQueuePolicy.STATE_RECEIVED,
            attemptCount = 0,
            lastAttemptMs = 0L,
            createdAtMs = now,
            ownerUid = cleanOwner,
            sessionGeneration = sessionGeneration,
            consentVersion = consentVersion
        )
        purgeExpiredAndCap(now)
        return true
    }

    fun drainQueued(ownerUid: String?, limit: Int = 200): List<Map<String, Any>> {
        quarantineUnownedLegacyRows()
        val now = clockMs()
        val staleCutoff = now - BankSignalQueuePolicy.STALE_PROCESSING_TIMEOUT_MS
        purgeExpiredAndCap(now)

        val cleanOwner = ownerUid?.trim().orEmpty()
        if (cleanOwner.isEmpty()) return emptyList()

        val eligible = rows.values
            .filter { row ->
                row.ownerUid == cleanOwner &&
                    row.attemptCount < BankSignalQueuePolicy.MAX_ATTEMPTS &&
                    (row.state == BankSignalQueuePolicy.STATE_RECEIVED ||
                        (row.state == BankSignalQueuePolicy.STATE_PROCESSING && row.lastAttemptMs < staleCutoff))
            }
            .sortedBy { it.postedAtMs }
            .take(limit.coerceAtLeast(1))

        val out = mutableListOf<Map<String, Any>>()
        for (row in eligible) {
            val title = cipher.decrypt(row.titleCiphertext, cleanOwner)
            val body = cipher.decrypt(row.bodyCiphertext, cleanOwner)
            if ((title.isBlank() && body.isBlank()) ||
                BankNotificationListenerService.containsOtpOrSecrets("$title $body")
            ) {
                rows.remove(row.notificationKey)
                continue
            }
            row.state = BankSignalQueuePolicy.STATE_PROCESSING
            row.attemptCount += 1
            row.lastAttemptMs = now
            out.add(
                mapOf(
                    "packageName" to row.packageName,
                    "title" to title,
                    "body" to body,
                    "postedAtEpochMs" to row.postedAtMs,
                    "notificationKey" to row.notificationKey,
                    "ownerUid" to cleanOwner,
                    "sessionGeneration" to row.sessionGeneration,
                    "consentVersion" to row.consentVersion
                )
            )
        }
        return out
    }

    fun ackDelivered(keys: List<String>, ownerUid: String?): Int {
        val cleanOwner = ownerUid?.trim().orEmpty()
        if (keys.isEmpty() || cleanOwner.isEmpty()) return 0
        var removed = 0
        for (key in keys) {
            if (key.isBlank()) continue
            val existing = rows[key]
            if (existing != null && existing.ownerUid == cleanOwner) {
                rows.remove(key)
                removed += 1
            }
        }
        return removed
    }

    fun clearAll(): Int {
        val count = rows.size
        rows.clear()
        return count
    }

    fun clearAll(ownerUid: String?): Int {
        val cleanOwner = ownerUid?.trim().orEmpty()
        if (cleanOwner.isEmpty()) return clearAll()
        val toRemove = rows.values.filter { it.ownerUid == cleanOwner }.map { it.notificationKey }
        for (k in toRemove) {
            rows.remove(k)
        }
        return toRemove.size
    }

    fun inspectRecord(notificationKey: String): BankSignalQueueRecord? = rows[notificationKey]

    fun totalRowCount(): Int = rows.size

    private fun purgeExpiredAndCap(now: Long) {
        val expiryCutoff = now - BankSignalQueuePolicy.RETENTION_TTL_MS
        val expiredKeys = rows.values
            .filter {
                it.state == BankSignalQueuePolicy.STATE_ACKNOWLEDGED ||
                    it.createdAtMs < expiryCutoff ||
                    it.attemptCount >= BankSignalQueuePolicy.MAX_ATTEMPTS
            }
            .map { it.notificationKey }
        for (k in expiredKeys) {
            rows.remove(k)
        }
        if (rows.size > BankSignalQueuePolicy.MAX_QUEUE_ROWS) {
            val overflow = rows.values
                .sortedByDescending { it.createdAtMs }
                .drop(BankSignalQueuePolicy.MAX_QUEUE_ROWS)
                .map { it.notificationKey }
            for (k in overflow) {
                rows.remove(k)
            }
        }
    }
}

/**
 * F10 / BG-01 / PRIV-003: Durable SQLite Append-Only Queue with UID Namespace Isolation,
 * Per-UID AES-256-GCM AAD Encryption (`lifeos_bank_queue_v2_<ownerUid>`), Explicit ACK Lifecycle
 * (`received` -> `processing` -> `acknowledged`), Legacy Quarantine, TTL Cleanup & Dead-Letter Cap (`MAX_ATTEMPTS = 5`).
 */
class LifeOsBankSignalQueueDb private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DB_NAME, null, DB_VERSION) {

    private val appContext: Context = context.applicationContext

    companion object {
        private const val DB_NAME = BankSignalQueuePolicy.DB_NAME
        private const val DB_VERSION = BankSignalQueuePolicy.DB_VERSION
        private const val TABLE_QUEUE = BankSignalQueuePolicy.TABLE_QUEUE
        private const val MAX_QUEUE_ROWS = BankSignalQueuePolicy.MAX_QUEUE_ROWS
        private const val MAX_ATTEMPTS = BankSignalQueuePolicy.MAX_ATTEMPTS
        private const val STALE_PROCESSING_TIMEOUT_MS = BankSignalQueuePolicy.STALE_PROCESSING_TIMEOUT_MS
        private const val RETENTION_TTL_MS = BankSignalQueuePolicy.RETENTION_TTL_MS
        private const val QUEUE_AAD = BankSignalQueuePolicy.LEGACY_QUEUE_AAD
        private const val STATE_RECEIVED = BankSignalQueuePolicy.STATE_RECEIVED
        private const val STATE_PROCESSING = BankSignalQueuePolicy.STATE_PROCESSING
        private const val STATE_ACKNOWLEDGED = BankSignalQueuePolicy.STATE_ACKNOWLEDGED
        private const val STATE_QUARANTINED_LEGACY = BankSignalQueuePolicy.STATE_QUARANTINED_LEGACY
        private val LOSV_MAGIC = byteArrayOf(
            'L'.code.toByte(),
            'O'.code.toByte(),
            'S'.code.toByte(),
            'V'.code.toByte()
        )

        @Volatile
        private var instance: LifeOsBankSignalQueueDb? = null

        fun aadForOwner(ownerUid: String): String = BankSignalQueuePolicy.aadForOwner(ownerUid)

        fun getInstance(context: Context): LifeOsBankSignalQueueDb {
            return instance ?: synchronized(this) {
                instance ?: LifeOsBankSignalQueueDb(context).also { db ->
                    db.migrateLegacyPrefsIfNeeded(context.applicationContext)
                    db.quarantineUnownedLegacyRows()
                    instance = db
                }
            }
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_QUEUE (
                notification_key TEXT PRIMARY KEY,
                package_name TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                posted_at_ms INTEGER NOT NULL,
                state TEXT NOT NULL DEFAULT '$STATE_RECEIVED',
                attempt_count INTEGER NOT NULL DEFAULT 0,
                last_attempt_ms INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                owner_uid TEXT NOT NULL DEFAULT '',
                session_generation INTEGER NOT NULL DEFAULT 0,
                consent_version INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent()
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_bank_queue_state_time ON $TABLE_QUEUE(state, posted_at_ms ASC)"
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_bank_queue_owner_state_time ON $TABLE_QUEUE(owner_uid, state, posted_at_ms ASC)"
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        db.beginTransaction()
        try {
            if (oldVersion < 2) {
                val existingColumns = mutableSetOf<String>()
                db.rawQuery("PRAGMA table_info($TABLE_QUEUE)", null).use { cursor ->
                    val nameIdx = cursor.getColumnIndex("name")
                    while (cursor.moveToNext()) {
                        if (nameIdx >= 0) {
                            existingColumns.add(cursor.getString(nameIdx))
                        }
                    }
                }
                if (existingColumns.isEmpty()) {
                    onCreate(db)
                } else {
                    if (!existingColumns.contains("owner_uid")) {
                        db.execSQL(
                            "ALTER TABLE $TABLE_QUEUE ADD COLUMN owner_uid TEXT NOT NULL DEFAULT ''"
                        )
                    }
                    if (!existingColumns.contains("session_generation")) {
                        db.execSQL(
                            "ALTER TABLE $TABLE_QUEUE ADD COLUMN session_generation INTEGER NOT NULL DEFAULT 0"
                        )
                    }
                    if (!existingColumns.contains("consent_version")) {
                        db.execSQL(
                            "ALTER TABLE $TABLE_QUEUE ADD COLUMN consent_version INTEGER NOT NULL DEFAULT 0"
                        )
                    }
                    db.execSQL(
                        "CREATE INDEX IF NOT EXISTS idx_bank_queue_owner_state_time ON $TABLE_QUEUE(owner_uid, state, posted_at_ms ASC)"
                    )
                    quarantineUnownedLegacyRowsInDb(db)
                }
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun quarantineUnownedLegacyRowsInDb(db: SQLiteDatabase): Int {
        val cv = ContentValues().apply {
            put("state", STATE_QUARANTINED_LEGACY)
        }
        return db.update(
            TABLE_QUEUE,
            cv,
            "(owner_uid IS NULL OR TRIM(owner_uid) = '') AND state != ?",
            arrayOf(STATE_QUARANTINED_LEGACY)
        )
    }

    @Synchronized
    fun quarantineUnownedLegacyRows(): Int {
        return try {
            val db = writableDatabase
            db.beginTransaction()
            try {
                val quarantined = quarantineUnownedLegacyRowsInDb(db)
                db.setTransactionSuccessful()
                quarantined
            } finally {
                db.endTransaction()
            }
        } catch (_: Exception) {
            0
        }
    }

    private fun encryptField(plaintext: String, ownerUid: String): String {
        val cipherBytes = LifeOsSecureVault.encryptBytes(
            appContext,
            plaintext.toByteArray(Charsets.UTF_8),
            aadForOwner(ownerUid)
        )
        return Base64.encodeToString(cipherBytes, Base64.NO_WRAP)
    }

    private fun decryptField(stored: String, ownerUid: String): String {
        val cleanOwner = ownerUid.trim()
        if (stored.isEmpty() || cleanOwner.isEmpty()) return ""
        val decoded = try {
            Base64.decode(stored, Base64.NO_WRAP)
        } catch (_: Exception) {
            return ""
        }
        val hasLosvMagic = decoded.size >= LOSV_MAGIC.size &&
            decoded[0] == LOSV_MAGIC[0] &&
            decoded[1] == LOSV_MAGIC[1] &&
            decoded[2] == LOSV_MAGIC[2] &&
            decoded[3] == LOSV_MAGIC[3]
        if (!hasLosvMagic) {
            return ""
        }
        // Fail-closed: NEVER fall back to legacy QUEUE_AAD ("bank_queue") for owned v2 rows!
        return try {
            val plainBytes = LifeOsSecureVault.decryptBytes(
                appContext,
                decoded,
                aadForOwner(cleanOwner)
            )
            String(plainBytes, Charsets.UTF_8)
        } catch (_: Exception) {
            ""
        }
    }

    private fun migrateLegacyPrefsIfNeeded(context: Context) {
        try {
            val prefs = context.getSharedPreferences(
                BankNotificationListenerService.PREFS_NAME,
                Context.MODE_PRIVATE
            )
            val raw = prefs.getString(BankNotificationListenerService.KEY_QUEUED_JSON, null)
            if (raw != null) {
                // PRIV-003: Legacy SharedPreferences queue entries have no owner_uid;
                // purge instead of attributing unowned notifications to a future user.
                prefs.edit().remove(BankNotificationListenerService.KEY_QUEUED_JSON).apply()
            }
        } catch (_: Exception) {
        }
    }

    @Synchronized
    fun enqueueReceived(
        notificationKey: String,
        packageName: String,
        title: String,
        body: String,
        postedAtEpochMs: Long
    ) {
        // Legacy overload without ownerUid is fail-closed: unowned rows cannot enter queue.
        return
    }

    @Synchronized
    fun enqueueReceived(
        notificationKey: String,
        packageName: String,
        title: String,
        body: String,
        postedAtEpochMs: Long,
        ownerUid: String,
        sessionGeneration: Long = 0L,
        consentVersion: Long = 0L
    ) {
        val cleanOwner = ownerUid.trim()
        if (notificationKey.isBlank() || packageName.isBlank() || cleanOwner.isEmpty()) return
        val now = System.currentTimeMillis()
        try {
            val encryptedTitle = encryptField(title, cleanOwner)
            val encryptedBody = encryptField(body, cleanOwner)
            val db = writableDatabase
            val cv = ContentValues().apply {
                put("notification_key", notificationKey)
                put("package_name", packageName)
                put("title", encryptedTitle)
                put("body", encryptedBody)
                put("posted_at_ms", postedAtEpochMs)
                put("state", STATE_RECEIVED)
                put("attempt_count", 0)
                put("last_attempt_ms", 0L)
                put("created_at_ms", now)
                put("owner_uid", cleanOwner)
                put("session_generation", sessionGeneration)
                put("consent_version", consentVersion)
            }
            db.insertWithOnConflict(TABLE_QUEUE, null, cv, SQLiteDatabase.CONFLICT_IGNORE)

            // Purge expired (> 7 days), dead-letter, or acknowledged rows and enforce bounded 1,000-row cap
            db.delete(
                TABLE_QUEUE,
                "state = ? OR created_at_ms < ? OR attempt_count >= ?",
                arrayOf(STATE_ACKNOWLEDGED, (now - RETENTION_TTL_MS).toString(), MAX_ATTEMPTS.toString())
            )
            db.execSQL(
                """
                DELETE FROM $TABLE_QUEUE
                WHERE notification_key IN (
                    SELECT notification_key FROM $TABLE_QUEUE
                    ORDER BY created_at_ms DESC
                    LIMIT -1 OFFSET $MAX_QUEUE_ROWS
                )
                """.trimIndent()
            )
        } catch (_: Exception) {
        }
    }

    @Synchronized
    fun drainQueued(ownerUid: String, limit: Int = 200): List<Map<String, Any>> {
        return claimDrainableBatch(limit = limit, ownerUid = ownerUid)
    }

    @Synchronized
    fun claimDrainableBatch(limit: Int = 200): List<Map<String, Any>> {
        return claimDrainableBatch(limit = limit, ownerUid = null)
    }

    @Synchronized
    fun claimDrainableBatch(limit: Int = 200, ownerUid: String?): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        val now = System.currentTimeMillis()
        val staleCutoff = now - STALE_PROCESSING_TIMEOUT_MS
        val expiryCutoff = now - RETENTION_TTL_MS
        val cleanOwner = ownerUid?.trim().orEmpty()
        try {
            val db = writableDatabase
            db.beginTransaction()
            try {
                // Quarantine any unowned legacy rows BEFORE querying any user batch
                quarantineUnownedLegacyRowsInDb(db)

                // Purge expired (> 7d) and dead-letter (>= MAX_ATTEMPTS) rows on every drain
                db.delete(
                    TABLE_QUEUE,
                    "state = ? OR created_at_ms < ? OR attempt_count >= ?",
                    arrayOf(STATE_ACKNOWLEDGED, expiryCutoff.toString(), MAX_ATTEMPTS.toString())
                )

                if (cleanOwner.isNotEmpty()) {
                    db.query(
                        TABLE_QUEUE,
                        arrayOf(
                            "notification_key",
                            "package_name",
                            "title",
                            "body",
                            "posted_at_ms",
                            "attempt_count",
                            "session_generation",
                            "consent_version"
                        ),
                        "owner_uid = ? AND (state = ? OR (state = ? AND last_attempt_ms < ?)) AND attempt_count < ?",
                        arrayOf(
                            cleanOwner,
                            STATE_RECEIVED,
                            STATE_PROCESSING,
                            staleCutoff.toString(),
                            MAX_ATTEMPTS.toString()
                        ),
                        null,
                        null,
                        "posted_at_ms ASC",
                        limit.coerceAtLeast(1).toString()
                    ).use { cursor ->
                        while (cursor.moveToNext()) {
                            val key = cursor.getString(0)
                            val pkg = cursor.getString(1)
                            val title = decryptField(cursor.getString(2), cleanOwner)
                            val body = decryptField(cursor.getString(3), cleanOwner)
                            val postedAt = cursor.getLong(4)
                            val attempts = cursor.getInt(5)
                            val rowSessionGen = cursor.getLong(6)
                            val rowConsentVer = cursor.getLong(7)

                            // Re-check OTP/secret or failed AEAD verification after decryption
                            if ((title.isBlank() && body.isBlank()) ||
                                BankNotificationListenerService.containsOtpOrSecrets("$title $body")
                            ) {
                                db.delete(
                                    TABLE_QUEUE,
                                    "notification_key = ? AND owner_uid = ?",
                                    arrayOf(key, cleanOwner)
                                )
                                continue
                            }

                            val upd = ContentValues().apply {
                                put("state", STATE_PROCESSING)
                                put("attempt_count", attempts + 1)
                                put("last_attempt_ms", now)
                            }
                            db.update(
                                TABLE_QUEUE,
                                upd,
                                "notification_key = ? AND owner_uid = ?",
                                arrayOf(key, cleanOwner)
                            )

                            out.add(
                                mapOf(
                                    "packageName" to pkg,
                                    "title" to title,
                                    "body" to body,
                                    "postedAtEpochMs" to postedAt,
                                    "notificationKey" to key,
                                    "ownerUid" to cleanOwner,
                                    "sessionGeneration" to rowSessionGen,
                                    "consentVersion" to rowConsentVer
                                )
                            )
                        }
                    }
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        } catch (_: Exception) {
        }
        return out
    }

    @Synchronized
    fun ackDelivered(keys: List<String>, ownerUid: String): Int {
        return acknowledgeKeys(keys = keys, ownerUid = ownerUid)
    }

    @Synchronized
    fun acknowledgeKeys(keys: List<String>): Int {
        return acknowledgeKeys(keys = keys, ownerUid = null)
    }

    @Synchronized
    fun acknowledgeKeys(keys: List<String>, ownerUid: String?): Int {
        val cleanOwner = ownerUid?.trim().orEmpty()
        if (keys.isEmpty() || cleanOwner.isEmpty()) return 0
        var removed = 0
        try {
            val db = writableDatabase
            db.beginTransaction()
            try {
                for (key in keys) {
                    if (key.isNotBlank()) {
                        removed += db.delete(
                            TABLE_QUEUE,
                            "notification_key = ? AND owner_uid = ?",
                            arrayOf(key, cleanOwner)
                        )
                    }
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        } catch (_: Exception) {
        }
        return removed
    }

    @Synchronized
    fun clearAll(): Int {
        return try {
            writableDatabase.delete(TABLE_QUEUE, null, null)
        } catch (_: Exception) {
            0
        }
    }

    @Synchronized
    fun clearAll(ownerUid: String?): Int {
        val cleanOwner = ownerUid?.trim().orEmpty()
        if (cleanOwner.isEmpty()) {
            return clearAll()
        }
        return try {
            writableDatabase.delete(
                TABLE_QUEUE,
                "owner_uid = ?",
                arrayOf(cleanOwner)
            )
        } catch (_: Exception) {
            0
        }
    }
}

/**
 * Privacy-first Android NotificationListenerService for Life OS.
 * - Disabled by default (`enabled = false`) and requires non-empty `activeOwnerUid`.
 * - Only inspects notifications from explicitly allowlisted Vietnamese bank packages.
 * - Drops any notification containing OTP, PIN, CVV, CVC, 3DS, passcode, or verification codes
 *   and non-balance promotional spam on-device BEFORE persisting.
 * - Redacts 13–19 digit card PANs before enqueueing UID-isolated encrypted rows into `LifeOsBankSignalQueueDb`.
 */
class BankNotificationListenerService : NotificationListenerService() {

    companion object {
        const val PREFS_NAME = "lifeos_bank_listener_prefs"
        const val KEY_ENABLED = "consent_enabled"
        const val KEY_SOUNDBOX_ENABLED = "voice_soundbox_enabled"
        const val KEY_PACKAGES = "allowed_packages"
        const val KEY_OWNER_UID = "active_owner_uid"
        const val KEY_SESSION_GENERATION = "active_session_generation"
        const val KEY_CONSENT_VERSION = "active_consent_version"
        const val KEY_QUEUED_JSON = "queued_notifications_json"

        @Volatile
        var eventSink: EventChannel.EventSink? = null

        private val OTP_PATTERNS = listOf(
            Regex(
                "\\b(otp|smart\\s*otp|digital\\s*otp|s-otp|m-otp|e-?otp|soft\\s*otp|3ds|cvv|cvc|passcode)\\b",
                RegexOption.IGNORE_CASE
            ),
            Regex(
                "\\bm[aã]\\s*(x[aá]c\\s*th[uự]c|x[aá]c\\s*nh[aậ]n|b[aả]o\\s*m[aậ]t|k[ií]ch\\s*ho[aạ]t|giao\\s*d[iị]ch|pin)\\b",
                RegexOption.IGNORE_CASE
            ),
            Regex(
                "\\b(verification|security|auth|authentication|activation|one[- ]?time)\\s*(code|pin|password|passcode)\\b",
                RegexOption.IGNORE_CASE
            ),
            Regex(
                "\\b(pin\\s*code|m[aậ]t\\s*kh[aẩ]u|kh[oô]ng\\s*chia\\s*s[eẻ]\\s*m[aã])\\b",
                RegexOption.IGNORE_CASE
            )
        )

        private val CARD_PAN_REGEX = Regex("\\b(?:\\d[ -]*?){12,18}\\d\\b")

        private val PROMO_MARKETING_REGEX = Regex(
            "(?<![\\p{L}\\p{N}])(khuy[eế]n\\s*m[aã]i|[uư]u\\s*[dđ][aã]i|vay\\s*nhanh|m[oở]\\s*th[eẻ]|gi[oơớờởỡợ]i\\s*thi[eệ]u\\s*b[aạ]n\\s*b[eè]|t[aặ]ng\\s+voucher|voucher|ho[aà]n\\s*ti[eề]n\\s*[dđ][eế]n|t[oố]i\\s*[dđ]a|c[oơ]\\s*h[oộ]i\\s*nh[aậ]n|tr[uú]ng\\s*th[uư][oở]ng|quay\\s*th[uư][oở]ng|gi[aả]m\\s*gi[aá]|flash\\s*sale)(?![\\p{L}\\p{N}])",
            RegexOption.IGNORE_CASE
        )

        private val BALANCE_CUE_REGEX = Regex(
            "(?:SD|S[oố]\\s*d[uư])\\s*[:=]?\\s*\\d",
            RegexOption.IGNORE_CASE
        )

        fun containsOtpOrSecrets(text: String): Boolean {
            if (text.isBlank()) return false
            return OTP_PATTERNS.any { it.containsMatchIn(text) }
        }

        fun redactCardNumbers(text: String): String {
            if (text.isEmpty()) return ""
            return CARD_PAN_REGEX.replace(text, "[REDACTED_CARD]")
        }

        fun isMarketingPromo(text: String): Boolean {
            if (text.isBlank()) return false
            return PROMO_MARKETING_REGEX.containsMatchIn(text) &&
                !BALANCE_CUE_REGEX.containsMatchIn(text)
        }

        private val BLOCKED_SMS_PACKAGES = setOf(
            "com.google.android.apps.messaging",
            "com.android.mms",
            "com.android.messaging",
            "com.samsung.android.messaging",
            "com.miui.mms",
            "com.coloros.mcs",
            "com.facebook.orca",
            "com.zing.zalo"
        )

        fun isBlockedSmsPackage(packageName: String?): Boolean {
            val clean = packageName?.trim()?.lowercase().orEmpty()
            if (clean.isEmpty()) return true
            if (BLOCKED_SMS_PACKAGES.contains(clean)) return true
            if (clean.endsWith(".mms") || clean.endsWith(".messaging")) return true
            return false
        }

        fun sanitizeAllowedPackages(packages: Iterable<String>): Set<String> {
            return packages
                .map { it.trim() }
                .filter { it.isNotEmpty() && !isBlockedSmsPackage(it) }
                .toSet()
        }

        fun clearListenerPreferences(context: Context) {
            try {
                context.applicationContext
                    .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putBoolean(KEY_ENABLED, false)
                    .putBoolean(KEY_SOUNDBOX_ENABLED, false)
                    .putStringSet(KEY_PACKAGES, emptySet())
                    .remove(KEY_OWNER_UID)
                    .putLong(KEY_SESSION_GENERATION, 0L)
                    .putLong(KEY_CONSENT_VERSION, 0L)
                    .remove(KEY_QUEUED_JSON)
                    .apply()
            } catch (_: Exception) {
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if ((sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KEY_ENABLED, false)
        val activeOwnerUid = prefs.getString(KEY_OWNER_UID, null)?.trim().orEmpty()
        val pkg = sbn.packageName ?: return
        val allowed = prefs.getStringSet(KEY_PACKAGES, emptySet()) ?: emptySet()
        // PRIV-003 + Google Play SMS Policy: require consent enabled AND non-empty ownerUid AND allowlisted non-SMS bank app BEFORE reading notification extras
        if (!BankSignalQueuePolicy.shouldCaptureNotification(enabled, activeOwnerUid, pkg, allowed)) {
            return
        }
        val sessionGeneration = prefs.getLong(KEY_SESSION_GENERATION, 0L)
        val consentVersion = prefs.getLong(KEY_CONSENT_VERSION, 0L)

        val extras = sbn.notification?.extras ?: return
        val rawTitle = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim().orEmpty()
        val shortText = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val subText = extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.trim().orEmpty()
        val baseBody = if (bigText.length >= shortText.length && bigText.isNotEmpty()) bigText else shortText
        val rawText = if (subText.isNotEmpty() && !baseBody.contains(subText)) "$baseBody $subText".trim() else baseBody
        if (rawTitle.isEmpty() && rawText.isEmpty()) return

        val combinedRaw = "$rawTitle $rawText"
        // Strict on-device OTP/secret block — never leaves the listener or enters local SQLite queue
        if (containsOtpOrSecrets(combinedRaw)) {
            return
        }
        // Drop obvious promotional / marketing notifications before storage
        if (isMarketingPromo(combinedRaw)) {
            return
        }

        val title = redactCardNumbers(rawTitle)
        val text = redactCardNumbers(rawText)

        // Optional Native Vietnamese "Loa Báo Tiền Về" (works even when app is closed!)
        if (prefs.getBoolean(KEY_SOUNDBOX_ENABLED, false)) {
            try {
                LifeOsSoundboxSpeaker.onBankNotificationCaptured(applicationContext, pkg, "$title $text")
            } catch (_: Exception) {
            }
        }

        val notifKey = BankSignalQueuePolicy.buildScopedNotificationKey(
            ownerUid = activeOwnerUid,
            sbnKey = sbn.key,
            packageName = pkg,
            postTimeMs = sbn.postTime,
            contentHash = (title + text).hashCode()
        )

        // F10 / BG-01 / PRIV-003: Persist UID-isolated AES-256-GCM encrypted payload in durable SQLite queue FIRST
        LifeOsBankSignalQueueDb.getInstance(applicationContext).enqueueReceived(
            notificationKey = notifKey,
            packageName = pkg,
            title = title,
            body = text,
            postedAtEpochMs = sbn.postTime,
            ownerUid = activeOwnerUid,
            sessionGeneration = sessionGeneration,
            consentVersion = consentVersion
        )

        val sink = eventSink
        val activeSecurityUid = LifeOsBridgeSecurity.currentActiveUserId()?.trim()
        if (sink != null && (activeSecurityUid == null || activeSecurityUid == activeOwnerUid)) {
            val payload = mapOf(
                "packageName" to pkg,
                "title" to title,
                "body" to text,
                "postedAtEpochMs" to sbn.postTime,
                "notificationKey" to notifKey,
                "ownerUid" to activeOwnerUid,
                "sessionGeneration" to sessionGeneration,
                "consentVersion" to consentVersion
            )
            sink.success(payload)
        } else if (sink == null && !LifeOsWidgetStore.isSignedOut(applicationContext)) {
            LifeOsWidgetStore.onBackgroundBankSignalCaptured(applicationContext)
        }
    }
}
