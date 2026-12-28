package com.m5ham3ds.raven23.downloads

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
}
