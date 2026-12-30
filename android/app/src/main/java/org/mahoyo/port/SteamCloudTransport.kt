package org.mahoyo.port

import `in`.dragonbra.javasteam.enums.EResult
import `in`.dragonbra.javasteam.protobufs.steamclient.Enums.ECloudStoragePersistState.k_ECloudStoragePersistStatePersisted
import `in`.dragonbra.javasteam.steam.handlers.steamcloud.AppFileChangeList
import `in`.dragonbra.javasteam.steam.handlers.steamcloud.SteamCloud
import `in`.dragonbra.javasteam.steam.steamclient.SteamClient
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.Date
import java.util.concurrent.TimeUnit.SECONDS
import java.util.zip.GZIPInputStream
import java.util.zip.ZipInputStream

/** Blocking, worker-thread only. Uses the caller's authenticated client and never deletes Cloud files. */
class SteamCloudTransport(
    private val client: SteamClient,
    private val clientId: Long,
    private val buildId: Long
) {
    private val cloud = requireNotNull(client.getHandler(SteamCloud::class.java))
    private val account = requireNotNull(client.steamID).convertToUInt64()

    class Entry internal constructor(
        val sha1: String, val size: Int, val timestamp: Long, internal val remotePath: String
    )
    class Snapshot internal constructor(
        val revision: Long, val files: Map<String, Entry>, internal val account: Long
    )

    private fun active() {
        if (Thread.currentThread().isInterrupted) throw InterruptedException("Cloud synchronization cancelled")
        check(account != 0L && client.steamID?.convertToUInt64() == account) { "Steam session changed" }
    }

    fun list(): Snapshot {
        active()
        val listing = cloud.getAppFileListChange(Installation.APP_ID, 0).get(60, SECONDS)
        return snapshot(listing, account)
    }

    fun verify(snapshot: Snapshot) {
        active()
        check(snapshot.account == account) { "Steam account changed" }
        val listing = cloud.getAppFileListChange(Installation.APP_ID, snapshot.revision).get(60, SECONDS)
        check(listing.currentChangeNumber == snapshot.revision) { "Cloud changed during sync" }
    }

    fun download(snapshot: Snapshot, name: String): ByteArray {
        active()
        check(snapshot.account == account) { "Steam account changed" }
        val entry = snapshot.files.getValue(name)
        val info = cloud.clientFileDownload(Installation.APP_ID, entry.remotePath).get(60, SECONDS)
        check(!info.encrypted && !info.isExplicitDelete && info.rawFileSize == entry.size &&
                hex(info.shaFile) == entry.sha1) { "Cloud file changed or unavailable" }
        val request = request(info.urlHost, info.urlPath)
        info.requestHeaders.forEach { request.addHeader(it.name, it.value) }
        return http.newCall(request.build()).execute().use { response ->
            check(response.isSuccessful) { "Cloud download HTTP ${response.code}" }
            decode(response.body.byteStream(), entry)
        }
    }

    fun upload(snapshot: Snapshot, files: Map<String, ByteArray>): Snapshot {
        val paths = files.mapValues { (name, data) ->
            require(data.size in 1..MAX_SAVE) { "Invalid save size" }
            snapshot.files[name]?.remotePath ?: newPath(name, snapshot.files)
        }
        verify(snapshot)
        if (files.isEmpty()) return snapshot
        require(clientId != 0L && buildId > 0) { "Missing Steam client or build ID" }
        val batch = cloud.beginAppUploadBatch(Installation.APP_ID, machineName = "Mahoyo Android",
            filesToUpload = paths.values.toList(), clientId = clientId, appBuildId = buildId).get(60, SECONDS)
        check(batch.batchID != 0L) { "Steam rejected Cloud upload" }
        try {
            check(batch.appChangeNumber == snapshot.revision + 1) { "Cloud changed before upload" }
            for ((name, data) in files) {
                active()
                val full = paths.getValue(name)
                val sha = digest(data)
                val info = cloud.beginFileUpload(Installation.APP_ID, data.size, data.size, sha,
                    Date(), full, canEncrypt = false, uploadBatchId = batch.batchID).get(60, SECONDS)
                check(!info.encryptFile) { "Steam requested encrypted Cloud storage" }
                for (block in info.blockRequests) {
                    active()
                    val request = request(block.urlHost, block.urlPath)
                    block.requestHeaders.forEach { request.addHeader(it.name, it.value) }
                    val method = when (block.httpMethod) {
                        3 -> "POST"
                        4 -> "PUT"
                        else -> error("Unsupported Cloud upload method")
                    }
                    val body = if (block.explicitBodyData.isNotEmpty()) {
                        block.explicitBodyData.toRequestBody()
                    } else {
                        require(block.blockLength in 0..data.size && block.blockOffset in 0L..(data.size - block.blockLength).toLong())
                        data.toRequestBody(offset = block.blockOffset.toInt(), byteCount = block.blockLength)
                    }
                    http.newCall(request.method(method, body).build()).execute().use { response ->
                        check(response.isSuccessful) { "Cloud upload HTTP ${response.code}" }
                    }
                }
                check(cloud.commitFileUpload(true, Installation.APP_ID, sha, full).get(60, SECONDS)) {
                    "Steam did not commit Cloud file"
                }
            }
            active()
            cloud.completeAppUploadBatch(Installation.APP_ID, batch.batchID).get(60, SECONDS)
        } catch (failure: Exception) {
            runCatching { cloud.completeAppUploadBatch(Installation.APP_ID, batch.batchID, EResult.Fail).get(30, SECONDS) }
            throw failure
        }
        val result = list()
        check(result.revision == batch.appChangeNumber &&
            files.all { (name, data) -> result.files[name]?.sha1 == hex(digest(data)) }) {
            "Could not verify committed Cloud files"
        }
        return result
    }

    companion object {
        private const val MAX_SAVE = 16 * 1024 * 1024
        private const val ROOT = "%GameInstall%"
        private val slot = Regex("WitchOnTheHolyNight[0-9]{3}\\.sud")
        private val http by lazy {
            OkHttpClient.Builder().connectTimeout(30, SECONDS).readTimeout(60, SECONDS)
                .followRedirects(false).build()
        }

        private fun request(host: String, path: String): Request.Builder {
            require(host.isNotBlank() && host.none { it in "/\\@?#" } && path.startsWith('/'))
            return Request.Builder().url("https://$host$path")
        }

        internal fun newPath(name: String, existing: Map<String, Entry> = emptyMap()): String {
            val root = existing["Witch.gdb"]?.remotePath?.removeSuffix("Witch.gdb") ?: ROOT
            if (name == "Witch.gdb") return root + name
            require(slot.matches(name)) { "Not a Steam save filename" }
            // Keep Steam's wire prefix and separators, including bare UserData/ paths.
            val sibling = existing.entries.firstOrNull { slot.matches(it.key) }
            val dir = sibling?.let { it.value.remotePath.removeSuffix(it.key) } ?: (root + "UserData/")
            return dir + name
        }

        internal fun snapshot(listing: AppFileChangeList, account: Long): Snapshot {
            check(!listing.isOnlyDelta) { "Incomplete Steam Cloud listing" }
            val files = linkedMapOf<String, Entry>()
            for (file in listing.files) {
                if (file.persistState != k_ECloudStoragePersistStatePersisted) continue
                val prefix = if (file.hasPathPrefixIndex) listing.pathPrefixes.getOrNull(file.pathPrefixIndex)
                    ?: error("Invalid Cloud path prefix") else ""
                val full = prefix + file.filename
                val path = full.replace('\\', '/').removePrefix(ROOT).removePrefix("/")
                val name = path.substringAfterLast('/')
                if (!name.equals("Witch.gdb", true) && !name.endsWith(".sud", true)) continue
                check(path == "Witch.gdb" || (slot.matches(name) && path == "UserData/$name")) {
                    "Unrecognized Steam save path"
                }
                // PC suffixes 120 and above are outside the manual save pages.
                if (name != "Witch.gdb" && name.removeSuffix(".sud").takeLast(3).toInt() >= ManualSlots.COUNT) continue
                check(file.rawFileSize in 1..MAX_SAVE && file.shaFile.size == 20) { "Invalid Cloud save metadata" }
                val entry = Entry(hex(file.shaFile), file.rawFileSize, file.timestamp.time / 1000, full)
                check(files.put(name, entry) == null) { "Ambiguous Steam Cloud filename" }
            }
            return Snapshot(listing.currentChangeNumber, files, account)
        }

        private fun digest(bytes: ByteArray) = MessageDigest.getInstance("SHA-1").digest(bytes)
        private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

        // Validate the raw save bytes against the listing even if Steam compressed the HTTP payload.
        internal fun decode(input: InputStream, entry: Entry): ByteArray {
            val wire = bounded(input, MAX_SAVE + 65536)
            if (wire.size == entry.size && hex(digest(wire)) == entry.sha1) return wire
            val data = when {
                wire.size >= 4 && wire[0] == 0x50.toByte() && wire[1] == 0x4b.toByte() ->
                    ZipInputStream(wire.inputStream()).use { zip ->
                        check(zip.nextEntry?.isDirectory == false) { "Missing Cloud save payload" }
                        val content = bounded(zip, entry.size)
                        check(zip.nextEntry == null) { "Ambiguous Cloud save payload" }
                        content
                    }
                wire.size > 2 && wire[0] == 0x1f.toByte() && wire[1] == 0x8b.toByte() ->
                    GZIPInputStream(wire.inputStream()).use { bounded(it, entry.size) }
                else -> error("Cloud save integrity check failed")
            }
            check(data.size == entry.size && hex(digest(data)) == entry.sha1) { "Cloud save integrity check failed" }
            return data
        }

        private fun bounded(input: InputStream, limit: Int): ByteArray {
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) return output.toByteArray()
                check(output.size() + n <= limit) { "Cloud save too large" }
                output.write(buffer, 0, n)
            }
        }
    }
}
