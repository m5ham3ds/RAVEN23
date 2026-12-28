package com.m5ham3ds.raven23.downloads

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

class PartialMp4InspectorTest {
    @Test
    fun acceptsOnlyCompleteInitAndAudioVideoMediaFragment() {
        val file = File.createTempFile("raven23-partial-", ".mp4")
        try {
            val bytes = byteArrayOf(
                *box("ftyp", ByteArray(8)),
                *box("moov", box("trak", box("mdia", box("hdlr", handler("vide")))) +
                    box("trak", box("mdia", box("hdlr", handler("soun"))))),
                *box("moof", ByteArray(16)),
                *box("mdat", ByteArray(300)),
            )
            file.writeBytes(bytes)
            assertTrue(hasPlayableFragmentedMp4Prefix(file))
            assertEquals(bytes.size.toLong(), playableFragmentedMp4PrefixLength(file))
        } finally {
            file.delete()
        }
    }

    @Test
    fun rejectsAnIncompleteMdatEvenWhenInitAndTracksExist() {
        val file = File.createTempFile("raven23-partial-", ".mp4")
        try {
            val init = box("ftyp", ByteArray(8)) +
                box(
                    "moov",
                    box("trak", box("mdia", box("hdlr", handler("vide")))) +
                        box("trak", box("mdia", box("hdlr", handler("soun")))),
                )
            val moof = box("moof", ByteArray(16))
            // The MP4 box declares 408 bytes, but the file contains only
            // its 8-byte header and 40 payload bytes. Do not zero-pad the
            // backing array, or the fixture would accidentally become complete.
            val incompleteMdat = ByteBuffer.allocate(8 + 40)
                .order(ByteOrder.BIG_ENDIAN)
                .putInt(8 + 400)
                .put("mdat".toByteArray(Charsets.US_ASCII))
                .put(ByteArray(40))
                .array()
            file.writeBytes(init + moof + incompleteMdat)
            assertFalse(hasPlayableFragmentedMp4Prefix(file))
            assertEquals(null, playableFragmentedMp4PrefixLength(file))
        } finally {
            file.delete()
        }
    }

    @Test
    fun rejectsMissingAudioOrVideoTrack() {
        val file = File.createTempFile("raven23-partial-", ".mp4")
        try {
            file.writeBytes(
                box("ftyp", ByteArray(8)) +
                    box("moov", box("trak", box("mdia", box("hdlr", handler("vide"))))) +
                    box("moof", ByteArray(16)) +
                    box("mdat", ByteArray(300)),
            )
            assertFalse(hasPlayableFragmentedMp4Prefix(file))
        } finally {
            file.delete()
        }
    }

    @Test
    fun reportsOnlyTheLastCompleteFragmentWhenTheNextFragmentIsStillBeingWritten() {
        val file = File.createTempFile("raven23-partial-", ".mp4")
        try {
            val init = box("ftyp", ByteArray(8)) +
                box(
                    "moov",
                    box("trak", box("mdia", box("hdlr", handler("vide")))) +
                        box("trak", box("mdia", box("hdlr", handler("soun")))),
                )
            val firstFragment = box("moof", ByteArray(16)) + box("mdat", ByteArray(300))
            val incompleteNext = ByteBuffer.allocate(8 + 20)
                .order(ByteOrder.BIG_ENDIAN)
                .putInt(8 + 400)
                .put("mdat".toByteArray(Charsets.US_ASCII))
                .put(ByteArray(20))
                .array()
            file.writeBytes(init + firstFragment + incompleteNext)
            assertEquals(
                (init.size + firstFragment.size).toLong(),
                playableFragmentedMp4PrefixLength(file),
            )
        } finally {
            file.delete()
        }
    }

    private fun handler(type: String): ByteArray =
        ByteArray(8) + type.toByteArray(Charsets.US_ASCII)

    private fun box(type: String, payload: ByteArray): ByteArray =
        ByteBuffer.allocate(8 + payload.size)
            .order(ByteOrder.BIG_ENDIAN)
            .putInt(8 + payload.size)
            .put(type.toByteArray(Charsets.US_ASCII))
            .put(payload)
            .array()
}
