package org.mahoyo.port

import com.google.protobuf.ByteString
import `in`.dragonbra.javasteam.protobufs.steamclient.Enums.ECloudStoragePersistState.k_ECloudStoragePersistStateDeleted
import `in`.dragonbra.javasteam.protobufs.steamclient.SteammessagesCloudSteamclient.CCloud_AppFileInfo
import `in`.dragonbra.javasteam.protobufs.steamclient.SteammessagesCloudSteamclient.CCloud_GetAppFileChangelist_Response
import `in`.dragonbra.javasteam.steam.handlers.steamcloud.AppFileChangeList
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.zip.GZIPOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class SteamCloudTransportTest {
    private val slot = "WitchOnTheHolyNight000.sud"
    private val bytes = "non-game test payload".toByteArray()
    private fun file(name: String) = CCloud_AppFileInfo.newBuilder().setFileName(name)
        .setRawFileSize(bytes.size).setTimeStamp(1234L)
        .setShaFile(ByteString.copyFrom(MessageDigest.getInstance("SHA-1").digest(bytes)))

    private fun listing() = CCloud_GetAppFileChangelist_Response.newBuilder()
        .setCurrentChangeNumber(12).addPathPrefixes("%GameInstall%UserData/")
        .addFiles(file(slot).setPathPrefixIndex(0)).addFiles(file("%GameInstall%Witch.gdb"))

    private fun read(raw: CCloud_GetAppFileChangelist_Response.Builder) =
        SteamCloudTransport.snapshot(AppFileChangeList(raw), 1L)

    @Test fun onlyManualSlotsThrough119AreSynced() {
        val last = "WitchOnTheHolyNight119.sud"
        val other = "WitchOnTheHolyNight120.sud"
        val files = read(listing().addFiles(file(last).setPathPrefixIndex(0)).addFiles(file(other).setPathPrefixIndex(0))).files
        assertTrue(last in files)
        assertFalse(other in files)
    }

    @Test fun resolvesOnlySteamGameSavesAndRetainsWirePaths() {
        val raw = listing()
            .addFiles(file("%GameInstall%UserData/slot1.whs"))
            .addFiles(file("WitchOnTheHolyNight120.sud").setPathPrefixIndex(0).setPersistState(k_ECloudStoragePersistStateDeleted))
        val snapshot = read(raw)
        assertEquals(setOf(slot, "Witch.gdb"), snapshot.files.keys)
        assertEquals(1234L, snapshot.files.getValue(slot).timestamp)
        for ((name, entry) in snapshot.files) assertEquals(SteamCloudTransport.newPath(name), entry.remotePath)
        assertThrows(IllegalArgumentException::class.java) { SteamCloudTransport.newPath("../$slot") }
        assertThrows(IllegalStateException::class.java) { read(listing().setIsOnlyDelta(true)) }
        assertThrows(IllegalStateException::class.java) { read(listing().addFiles(file("UserData/$slot"))) }
    }

    @Test fun followsExistingSteamPathsAndRejectsUnrecognizedSlotRoots() {
        val next = "WitchOnTheHolyNight001.sud"
        for (dir in listOf("UserData/", "%GameInstall%/UserData/", "%GameInstall%UserData\\")) {
            val snapshot = read(listing().setPathPrefixes(0, dir))
            assertEquals(dir + next, SteamCloudTransport.newPath(next, snapshot.files))
        }
        val gdbOnly = read(listing().clearFiles().addFiles(file("Witch.gdb")))
        assertEquals("UserData/$next", SteamCloudTransport.newPath(next, gdbOnly.files))
        for (dir in listOf("%GameInstall%Other/", "%GameInstall%UserData/../")) {
            assertThrows(IllegalStateException::class.java) { read(listing().setPathPrefixes(0, dir)) }
        }
    }

    @Test fun validatesRawAndCompressedSavesAgainstListedContent() {
        val entry = read(listing()).files.getValue(slot)
        fun gzip(b: ByteArray) = ByteArrayOutputStream().also { GZIPOutputStream(it).use { out -> out.write(b) } }.toByteArray()
        fun zip(count: Int) = ByteArrayOutputStream().also {
            ZipOutputStream(it).use { out ->
                repeat(count) { i -> out.putNextEntry(ZipEntry("save$i")); out.write(bytes) }
            }
        }.toByteArray()
        for (payload in listOf(bytes, gzip(bytes), zip(1))) {
            assertArrayEquals(bytes, SteamCloudTransport.decode(payload.inputStream(), entry))
        }
        for (payload in listOf(bytes.reversedArray(), gzip(bytes.reversedArray()), gzip(bytes + bytes), zip(2))) {
            assertThrows(IllegalStateException::class.java) { SteamCloudTransport.decode(payload.inputStream(), entry) }
        }
    }
}
