package com.m5ham3ds.raven23.downloads

import android.content.pm.ServiceInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.nio.file.Files

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class OfflineExportJournalTest {
    @Test
    fun journalIsRecoverableFromANewInstance() {
        val directory = Files.createTempDirectory("raven23-export-journal").toFile()
        try {
            val file = directory.resolve("active-job")
            OfflineExportJournal(file).save("movie_42")
            assertEquals("movie_42", OfflineExportJournal(file).current())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun clearingAnOlderJobCannotClearANewerJob() {
        val directory = Files.createTempDirectory("raven23-export-journal").toFile()
        try {
            val journal = OfflineExportJournal(directory.resolve("active-job"))
            journal.save("movie_old")
            journal.save("movie_new")
            journal.clear("movie_old")
            assertEquals("movie_new", journal.current())
            journal.clear("movie_new")
            assertNull(journal.current())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun offlineExportUsesMediaProcessingForegroundTypeOnAndroid15AndLater() {
        assertEquals(
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            offlineExportForegroundServiceType(34),
        )
        assertEquals(
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING,
            offlineExportForegroundServiceType(35),
        )
    }

    @Test
    fun backgroundExportQueueIsFifoAndDeduplicatesActiveAndPendingIds() {
        val queue = OfflineExportQueue()
        assertTrue(queue.enqueue("movie_1"))
        assertFalse(queue.enqueue("movie_1"))
        assertEquals("movie_1", queue.takeNext())
        assertFalse(queue.enqueue("movie_1"))

        assertTrue(queue.enqueue("episode_2"))
        assertNull(queue.takeNext())
        queue.complete("movie_1")

        assertEquals("episode_2", queue.takeNext())
        assertFalse(queue.enqueue("episode_2"))
        queue.complete("episode_2")
        assertTrue(queue.isIdle())
    }

    @Test
    fun removingAPendingExportLeavesTheActiveExportUntouched() {
        val queue = OfflineExportQueue()
        assertTrue(queue.enqueue("movie_active"))
        assertTrue(queue.enqueue("movie_pending"))
        assertEquals("movie_active", queue.takeNext())

        assertTrue(queue.removePending("movie_pending"))
        assertFalse(queue.removePending("movie_active"))
        assertTrue(queue.isActive("movie_active"))
        assertNull(queue.takeNext())
        queue.complete("movie_active")
        assertTrue(queue.isIdle())
    }
}
