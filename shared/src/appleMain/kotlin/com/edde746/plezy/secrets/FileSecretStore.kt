package com.edde746.plezy.secrets

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import platform.Foundation.NSData
import platform.Foundation.NSFileManager
import platform.Foundation.NSHomeDirectory
import platform.Foundation.create
import platform.Foundation.dataWithContentsOfFile
import platform.Foundation.writeToFile
import platform.posix.chmod
import platform.posix.memcpy

/**
 * Aroha (macOS): [SecretStore] as one 0600 file per key in `~/Library/Application Support/Aroha/secrets` (0700).
 *
 * Plezy keeps Mac secrets in the data protection keychain, which only a team-signed app may use; Aroha's Mac builds are
 * ad-hoc signed, so every keychain call there fails with -34018. Files are named by a hash of the key, so any key has a valid name; each file starts with its key, so a prefix scan reads them back.
 */
@OptIn(ExperimentalForeignApi::class)
class FileSecretStore(private val directory: String = defaultDirectory()) : SecretStore {
    private val files = NSFileManager.defaultManager

    override suspend fun get(key: String): ByteArray? = withContext(Dispatchers.IO) {
        val (stored, value) = read(path(key)) ?: return@withContext null
        if (stored == key) value else null
    }

    /** A file's key and value: the key's UTF-8 length (4 bytes, big endian), the key, then the value. */
    private fun read(file: String): Pair<String, ByteArray>? {
        val data = NSData.dataWithContentsOfFile(file) ?: return null
        val length = data.length.toInt()
        val bytes = ByteArray(length)
        if (length > 0) bytes.usePinned { memcpy(it.addressOf(0), data.bytes, data.length) }
        if (length < 4) return null
        val n = ((bytes[0].toInt() and 0xFF) shl 24) or ((bytes[1].toInt() and 0xFF) shl 16) or
            ((bytes[2].toInt() and 0xFF) shl 8) or (bytes[3].toInt() and 0xFF)
        if (n < 0 || 4 + n > length) return null
        return bytes.copyOfRange(4, 4 + n).decodeToString() to bytes.copyOfRange(4 + n, length)
    }

    override suspend fun put(key: String, value: ByteArray) = withContext(Dispatchers.IO) {
        lock.withLock {
            ensureDirectory()
            val k = key.encodeToByteArray()
            val n = k.size
            val record = byteArrayOf((n ushr 24).toByte(), (n ushr 16).toByte(), (n ushr 8).toByte(), n.toByte()) + k + value
            val data = record.usePinned { NSData.create(bytes = it.addressOf(0), length = record.size.toULong()) }
            val target = path(key)
            val temp = "$target.tmp"
            check(data.writeToFile(temp, atomically = false)) { "secret write failed" }
            chmod(temp, 0x180u) // 0600
            files.removeItemAtPath(target, null)
            check(files.moveItemAtPath(temp, target, null)) { "secret write failed" }
        }
    }

    override suspend fun delete(key: String) = withContext(Dispatchers.IO) {
        lock.withLock { files.removeItemAtPath(path(key), null); Unit }
    }

    override suspend fun deleteAll(prefix: String) = withContext(Dispatchers.IO) {
        lock.withLock {
            for (name in names()) {
                val key = read("$directory/$name")?.first ?: continue
                if (key.startsWith(prefix)) files.removeItemAtPath("$directory/$name", null)
            }
        }
    }

    fun hasAny(): Boolean = names().isNotEmpty()

    private fun names(): List<String> =
        files.contentsOfDirectoryAtPath(directory, null)?.mapNotNull { it as? String }.orEmpty().filter { it.startsWith("s-") }

    private fun ensureDirectory() {
        if (!files.fileExistsAtPath(directory)) {
            files.createDirectoryAtPath(directory, withIntermediateDirectories = true, attributes = null, error = null)
        }
        chmod(directory, 0x1C0u) // 0700
    }

    private fun path(key: String) = "$directory/s-${hash(key)}"

    companion object {
        private val lock = Mutex()

        fun defaultDirectory(): String = NSHomeDirectory() + "/Library/Application Support/Aroha/secrets"

        /** Two 64-bit FNV-1a hashes of the key: a short file name for any key (names stop at 255 bytes). */
        private fun hash(key: String): String {
            val bytes = key.encodeToByteArray()
            fun fnv(seed: ULong): String {
                var h = seed
                for (b in bytes) { h = h xor (b.toUByte().toULong()); h *= 0x100000001b3UL }
                return h.toString(16).padStart(16, '0')
            }
            return fnv(0xcbf29ce484222325UL) + fnv(0x84222325cbf29ce4UL)
        }
    }
}
