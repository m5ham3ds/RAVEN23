package com.m5ham3ds.raven23.downloads

import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import android.net.Uri
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadRequest
import androidx.media3.exoplayer.offline.DownloadProgress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The unified offline BetterPlayer path depends on these completed-cache contracts. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class StreamDownloadStorePlayerContractTest {
    @Test
    fun currentDownloadSnapshotOverridesPersistedProgressAndKeepsTerminalRows() {
        fun download(id: String, state: Int, bytes: Long, percent: Float): Download {
            val request = DownloadRequest.Builder(
                id,
                Uri.parse("https://media.example/$id.m3u8"),
            ).build()
            return Download(
                request,
                state,
                1L,
                2L,
                -1L,
                Download.STOP_REASON_NONE,
                Download.FAILURE_REASON_NONE,
                DownloadProgress().apply {
                    bytesDownloaded = bytes
                    percentDownloaded = percent
                },
            )
        }

        val persistedActive = download("active", Download.STATE_DOWNLOADING, 100L, 1f)
        val persistedComplete = download("complete", Download.STATE_COMPLETED, 900L, 100f)
        val liveActive = download("active", Download.STATE_DOWNLOADING, 450L, 4.5f)

        val merged = mergeCurrentDownloadSnapshots(
            listOf(persistedActive, persistedComplete),
            listOf(liveActive),
        )

        assertEquals(2, merged.size)
        assertEquals(450L, merged.single { it.request.id == "active" }.bytesDownloaded)
        assertEquals(4.5f, merged.single { it.request.id == "active" }.percentDownloaded)
        assertEquals(Download.STATE_COMPLETED, merged.single { it.request.id == "complete" }.state)
    }

    @Test
    fun terminalDownloadSnapshotOverridesAStalePersistedActiveRow() {
        fun download(id: String, state: Int, bytes: Long): Download {
            val request = DownloadRequest.Builder(
                id,
                Uri.parse("https://media.example/$id.m3u8"),
            ).build()
            return Download(
                request,
                state,
                1L,
                2L,
                -1L,
                Download.STOP_REASON_NONE,
                Download.FAILURE_REASON_NONE,
                DownloadProgress().apply { bytesDownloaded = bytes },
            )
        }

        val staleIndexRow = download("finished", Download.STATE_DOWNLOADING, 1_000L)
        val completedSnapshot = download("finished", Download.STATE_COMPLETED, 4_000L)
        val merged = mergeCurrentDownloadSnapshots(
            listOf(staleIndexRow),
            listOf(completedSnapshot),
        )

        assertEquals(1, merged.size)
        assertEquals(Download.STATE_COMPLETED, merged.single().state)
        assertEquals(4_000L, merged.single().bytesDownloaded)
    }

    @Test
    fun retryAfterSourceCompletionDoesNotRequeueTheOriginalDownload() {
        assertFalse(shouldRequeueSourceForOfflineRetry(Download.STATE_COMPLETED))
    }

    @Test
    fun retryBeforeSourceCompletionStillRequeuesTheOriginalDownload() {
        assertTrue(shouldRequeueSourceForOfflineRetry(Download.STATE_DOWNLOADING))
        assertTrue(shouldRequeueSourceForOfflineRetry(Download.STATE_FAILED))
        assertTrue(shouldRequeueSourceForOfflineRetry(Download.STATE_STOPPED))
    }

    @Test
    fun streamingExportErrorsWaitForSourceCompletionInsteadOfFailingTheCard() {
        assertTrue(shouldWaitForOfflineExportRecovery(Download.STATE_DOWNLOADING))
        assertTrue(shouldWaitForOfflineExportRecovery(Download.STATE_QUEUED))
        assertTrue(shouldWaitForOfflineExportRecovery(Download.STATE_STOPPED))
        assertTrue(shouldWaitForOfflineExportRecovery(Download.STATE_RESTARTING))
        assertFalse(shouldWaitForOfflineExportRecovery(Download.STATE_COMPLETED))
        assertFalse(shouldWaitForOfflineExportRecovery(Download.STATE_FAILED))
        assertEquals(
            OfflineExportRecoveryDecision.WAIT_FOR_SOURCE,
            offlineExportRecoveryDecision(Download.STATE_DOWNLOADING, false),
        )
    }

    @Test
    fun shortStagedExportIsRebuiltFromTheCompletedLocalCache() {
        assertEquals(
            OfflineExportRecoveryDecision.REBUILD_FROM_COMPLETED_CACHE,
            offlineExportRecoveryDecision(Download.STATE_COMPLETED, false),
        )
        assertEquals(
            OfflineExportRecoveryDecision.FINALIZE_STAGED_EXPORT,
            offlineExportRecoveryDecision(Download.STATE_COMPLETED, true),
        )
        assertEquals(
            OfflineExportRecoveryDecision.FAIL,
            offlineExportRecoveryDecision(Download.STATE_FAILED, false),
        )
    }

    @Test
    fun assSubtitleIsConvertedToWebVttAndOverrideTagsNeverReachPlayerText() {
        val source = """
            [Script Info]
            Title: Arabic test
            [Events]
            Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            Dialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,مرحبا {\3c&HAA9600&\fnArabic Typesetting\fs28}بك\Nالسطر الثاني
        """.trimIndent()
        val normalized = OfflineSubtitleFormat.normalizeForPlayback(
            source,
            requestedFormat = "ass",
            sourceUrl = "https://cdn.example/subtitle.ass?token=private",
        )
        assertEquals("vtt", normalized.extension)
        assertTrue(normalized.content.startsWith("WEBVTT"))
        assertTrue(normalized.content.contains("مرحبا بك\nالسطر الثاني"))
        assertFalse(normalized.content.contains("{"))
        assertFalse(normalized.content.contains("Arabic Typesetting"))
        assertFalse(normalized.content.contains("\\3c"))
    }

    @Test
    fun ssaSidecarFormatIsRecognizedAndSanitizedForDisplay() {
        assertEquals(
            "vtt",
            OfflineSubtitleFormat.extension("ssa", "https://cdn.example/track.ssa?token=private"),
        )
        assertEquals(
            "Arabic",
            OfflineSubtitleFormat.displayName(
                "/data/user/0/com.raven23/files/offline_subtitles/Arabic.ass",
                "https://cdn.example/track.ssa",
            ),
        )
        assertEquals(
            "English",
            OfflineSubtitleFormat.displayName("English.srt", "https://cdn.example/caption.srt"),
        )
    }

    @Test
    fun hlsOfflineManifestRequiresEndListAndKnownDuration() {
        assertEquals(null, hlsOfflineDurationMs(false, 42_000_000L))
        assertEquals(null, hlsOfflineDurationMs(true, 0L))
        assertEquals(42_000L, hlsOfflineDurationMs(true, 42_000_000L))
    }

    @Test
    fun dashOfflineManifestMustBeStaticAndHaveKnownDuration() {
        assertEquals(null, dashOfflineDurationMs(true, 2_400_000L))
        assertEquals(null, dashOfflineDurationMs(false, -1L))
        assertEquals(2_400_000L, dashOfflineDurationMs(false, 2_400_000L))
    }

    @Test
    fun finiteManifestDurationMustMatchTheRequestedTitleNotAShortClip() {
        assertTrue(isOfflineManifestDurationCompatible(2_700_000L, 2_800_000L))
        assertFalse(isOfflineManifestDurationCompatible(10_000L, 2_800_000L))
        assertFalse(isOfflineManifestDurationCompatible(0L, 2_800_000L))
    }

    @Test
    fun sourceCompletionFinalizesTheExistingStagedExportInsteadOfStartingOver() {
        assertEquals(
            OfflineExportCompletionDecision.FINALIZE_STAGED_EXPORT,
            offlineExportCompletionDecision(Download.STATE_COMPLETED, true),
        )
        assertEquals(
            OfflineExportCompletionDecision.FAIL_WITHOUT_STAGED_EXPORT,
            offlineExportCompletionDecision(Download.STATE_COMPLETED, false),
        )
        assertEquals(
            OfflineExportCompletionDecision.WAIT_FOR_DOWNLOAD,
            offlineExportCompletionDecision(Download.STATE_DOWNLOADING, true),
        )
    }

    @Test
    fun exportCannotBeFinalizedWhileOnlyAPartialDownloadExists() {
        assertFalse(canFinalizeOfflineExport(Download.STATE_DOWNLOADING))
        assertFalse(canFinalizeOfflineExport(Download.STATE_QUEUED))
        assertFalse(canFinalizeOfflineExport(Download.STATE_STOPPED))
        assertFalse(canFinalizeOfflineExport(Download.STATE_RESTARTING))
        assertTrue(canFinalizeOfflineExport(Download.STATE_COMPLETED))
    }

    @Test
    fun cacheOnlyReadFactoryDoesNotBlockWhenTheDownloaderOwnsTheNextSpan() {
        assertEquals(0, cacheOnlyReadFlags())
    }

    @Test
    fun progressiveContainersMapToMedia3ProgressiveMimeTypes() {
        assertEquals(MimeTypes.VIDEO_MP4, progressiveMimeType("mp4"))
        assertEquals(MimeTypes.VIDEO_MP4, progressiveMimeType("progressive"))
        assertEquals(MimeTypes.VIDEO_WEBM, progressiveMimeType("webm"))
    }

    @Test
    fun refreshedLinksRespectDeclaredContainerForOpaqueSignedUrls() {
        assertEquals(
            "mp4",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = "mp4",
                url = "https://cdn.example/stream?token=signed",
            ),
        )
        assertEquals(
            "webm",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = "webm",
                url = "https://cdn.example/stream?token=signed",
            ),
        )
        assertEquals(
            "hls",
            downloadLinkFormat(
                isM3u8 = true,
                isDash = false,
                declaredContainer = "mp4",
                url = "https://cdn.example/stream?token=signed",
            ),
        )
        assertEquals(
            "hls",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = null,
                url = "https://cdn.example/master.m3u8?token=signed",
            ),
        )
        assertEquals(
            "dash",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = null,
                url = "https://cdn.example/manifest.mpd?token=signed",
            ),
        )
        assertEquals(
            "mp4",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = null,
                url = "https://cdn.example/VIDEO.MP4?token=signed#segment",
            ),
        )
        assertEquals(
            "webm",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = null,
                url = "https://cdn.example/video.webm?token=signed",
            ),
        )
        assertEquals(
            "progressive",
            downloadLinkFormat(
                isM3u8 = false,
                isDash = false,
                declaredContainer = null,
                url = "https://cdn.example/stream?token=signed",
            ),
        )
    }

    @Test
    fun selectedVideoHeightUsesExactAdvertisedRendition() {
        assertEquals(
            1080,
            requireExactVideoHeight(1080, listOf(480, 720, 1080)),
        )
        assertEquals(
            720,
            requireExactVideoHeight(720, listOf(480, 720, 1080)),
        )
    }

    @Test(expected = IllegalStateException::class)
    fun missingSelectedVideoHeightFailsInsteadOfChoosingLowerRendition() {
        requireExactVideoHeight(1080, listOf(480, 720))
    }

    @Test(expected = IllegalArgumentException::class)
    fun unsupportedProgressiveContainerIsRejected() {
        progressiveMimeType("torrent")
    }

    @Test
    fun offlineExportWatchdogHasABoundedDeadline() {
        assertFalse(isOfflineExportTimedOut(1_000L, 1_000L, 30_000L))
        assertFalse(isOfflineExportTimedOut(1_000L, 30_999L, 30_000L))
        assertTrue(isOfflineExportTimedOut(1_000L, 31_000L, 30_000L))
        assertFalse(isOfflineExportTimedOut(31_000L, 30_000L, 30_000L))
        assertFalse(isOfflineExportTimedOut(1_000L, 31_000L, 0L))
    }

    @Test
    fun cacheOnlyExportDoesNotAbortOnExpectedGapsBetweenDownloadedSpans() {
        assertEquals(C.TIME_UNSET, offlineExportMaxDelayBetweenMuxerSamplesUs())
        assertEquals(30L * 60L * 1000L, OFFLINE_EXPORT_TIMEOUT_MS)
    }

    @Test
    fun offlineExportRejectsShortSegmentsButAllowsSmallRuntimeDifferences() {
        assertTrue(isOfflineExportDurationComplete(2_880_000L, 2_880_000L))
        assertTrue(isOfflineExportDurationComplete(2_770_000L, 2_880_000L))
        assertFalse(isOfflineExportDurationComplete(60_000L, 2_880_000L))
        assertFalse(isOfflineExportDurationComplete(0L, 2_880_000L))
        assertFalse(isOfflineExportDurationComplete(180_000L, 0L))
        assertFalse(isOfflineExportDurationComplete(-1L, 0L))
    }

    @Test
    fun offlineExportRequiresBothVideoAndAudioTracks() {
        assertTrue(isOfflineExportTrackSetComplete(true, true))
        assertFalse(isOfflineExportTrackSetComplete(true, false))
        assertFalse(isOfflineExportTrackSetComplete(false, true))
        assertFalse(isOfflineExportTrackSetComplete(false, false))
    }

    @Test
    fun vixSrcRefreshBuildsNewSignedMasterPlaylistUrlFromEmbed() {
        val html = """
            <script>
              window.masterPlaylist = { url: "/master.m3u8?asset=movie-42" };
              const signing = {"token":"new-token-123","expires":"1893456000"};
            </script>
        """.trimIndent()

        val renewed = vixSrcMasterPlaylistUrl(
            html,
            "https://vixsrc.to/embed/42",
        )

        assertTrue(renewed!!.startsWith("https://vixsrc.to/master.m3u8?"))
        assertTrue(renewed.contains("asset=movie-42"))
        assertTrue(renewed.contains("token=new-token-123"))
        assertTrue(renewed.contains("expires=1893456000"))
        assertTrue(renewed.contains("h=1"))
        assertTrue(renewed.contains("lang=en"))
    }

    @Test
    fun vixSrcRefreshResolvesRelativeAndProtocolRelativeEmbedUrls() {
        assertEquals(
            "https://vixsrc.to/embed/player",
            resolveVixSrcUrl("https://vixsrc.to/api/movie/42", "/embed/player"),
        )
        assertEquals(
            "https://cdn.vixsrc.to/embed/player",
            resolveVixSrcUrl("https://vixsrc.to/api/movie/42", "//cdn.vixsrc.to/embed/player"),
        )
    }

    @Test
    fun initialDownloadMustFitEstimateAndTwoHundredMiBReserve() {
        val reserve = OFFLINE_STORAGE_RESERVE_BYTES
        val estimate = 50L * 1024L * 1024L
        assertFalse(hasEnoughStorageToStart(reserve, null))
        assertFalse(hasEnoughStorageToStart(reserve + estimate, estimate))
        assertTrue(hasEnoughStorageToStart(reserve + estimate + 1L, estimate))
    }

    @Test
    fun activeDownloadPausesWhenStorageReachesTwoHundredMiB() {
        val reserve = OFFLINE_STORAGE_RESERVE_BYTES
        assertTrue(shouldPauseForLowStorage(reserve))
        assertTrue(shouldPauseForLowStorage(reserve - 1L))
        assertFalse(shouldPauseForLowStorage(reserve + 1L))
    }

    @Test
    fun resumeRequiresSpaceForOnlyTheEstimatedRemainingBytes() {
        val reserve = OFFLINE_STORAGE_RESERVE_BYTES
        val total = 500L * 1024L * 1024L
        val downloaded = 350L * 1024L * 1024L
        val remaining = total - downloaded
        assertFalse(hasEnoughStorageToResume(reserve + remaining, total, downloaded))
        assertTrue(hasEnoughStorageToResume(reserve + remaining + 1L, total, downloaded))
    }

    @Test
    fun unknownSizeStillRequiresTheTwoHundredMiBReserve() {
        val reserve = OFFLINE_STORAGE_RESERVE_BYTES
        assertFalse(hasEnoughStorageToResume(reserve, null, 0L))
        assertTrue(hasEnoughStorageToResume(reserve + 1L, null, 0L))
    }

    @Test
    fun selectedSrtSubtitleKeepsSrtExtensionAndIsConvertedToSubRip() {
        assertEquals(
            "srt",
            OfflineSubtitleFormat.extension(
                requestedFormat = "SRT",
                sourceUrl = "https://subtitles.example/download?id=42",
            ),
        )
        assertEquals(
            "vtt",
            OfflineSubtitleFormat.extension(
                requestedFormat = "WebVTT",
                sourceUrl = "https://subtitles.example/download?id=42",
            ),
        )
        assertEquals(
            "srt",
            OfflineSubtitleFormat.extension(
                requestedFormat = null,
                sourceUrl = "https://subtitles.example/subtitle.srt?token=abc",
            ),
        )

        val converted = OfflineSubtitleFormat.webVttToSrt(
            """
            WEBVTT

            00:00:01.200 --> 00:00:02.500 align:start
            Hello, crew!

            00:00:03.000 --> 00:00:04.250
            Second line
            """.trimIndent(),
        )
        assertEquals(
            "1\n00:00:01,200 --> 00:00:02,500\nHello, crew!\n\n" +
                "2\n00:00:03,000 --> 00:00:04,250\nSecond line\n",
            converted,
        )
    }

    @Test
    fun movieExportUsesOnlyTheMovieTitle() {
        assertEquals(
            "Dune Part Two",
            OfflineExportFileNames.buildStem(
                title = "Dune Part Two",
                isMovie = true,
                season = -1,
                episode = -1,
                episodeLabel = "",
            ),
        )
    }

    @Test
    fun episodeExportIncludesSeasonEpisodeAndEpisodeName() {
        assertEquals(
            "ONE PIECE - S02E07 - The Adventure Begins",
            OfflineExportFileNames.buildStem(
                title = "ONE PIECE",
                isMovie = false,
                season = 2,
                episode = 7,
                episodeLabel = "S02 • E07 The Adventure Begins • From Server",
            ),
        )
    }

    @Test
    fun episodeFolderStemRemainsTheSeriesTitle() {
        assertEquals(
            "ONE PIECE",
            OfflineExportFileNames.sanitize("ONE PIECE"),
        )
    }

    @Test
    fun exportTitleSanitizerRemovesUnsafePathCharacters() {
        assertEquals(
            "One_ Piece_ Season 2",
            OfflineExportFileNames.sanitize("One/ Piece: Season 2"),
        )
    }

    @Test
    fun exportTitleSanitizerReplacesAllUnsafeCharactersAndNormalizesWhitespace() {
        assertEquals(
            "A_B_C_D_E_F_G_H_",
            OfflineExportFileNames.sanitize("""A/B:C*D?E"F<G>H|"""),
        )
        assertEquals(
            "________",
            OfflineExportFileNames.sanitize(""" /:*?"<>| """),
        )
        assertEquals(
            "RAVEN23 video",
            OfflineExportFileNames.sanitize("   "),
        )
    }

    @Test
    fun episodeLabelRemovesOnlyTheSeasonEpisodePrefixAndProviderAttribution() {
        assertEquals(
            "ONE PIECE - S02E07 - The Adventure Begins",
            OfflineExportFileNames.buildStem(
                title = "ONE PIECE",
                isMovie = false,
                season = 2,
                episode = 7,
                episodeLabel = "S02 • E07 The Adventure Begins • From Server",
            ),
        )
        assertEquals(
            "ONE PIECE - S02E07 - The Adventure Begins",
            OfflineExportFileNames.buildStem(
                title = "ONE PIECE",
                isMovie = false,
                season = 2,
                episode = 7,
                episodeLabel = "S02E07 The Adventure Begins • Server 1",
            ),
        )
    }

    @Test
    fun progressiveCacheExportRequiresACompletedMp4WithMatchingByteCount() {
        assertTrue(
            canCopyProgressiveMp4FromCache(
                state = Download.STATE_COMPLETED,
                mimeType = MimeTypes.VIDEO_MP4,
                contentLength = 120L,
                bytesDownloaded = 120L,
            ),
        )
        assertFalse(
            canCopyProgressiveMp4FromCache(
                state = Download.STATE_DOWNLOADING,
                mimeType = MimeTypes.VIDEO_MP4,
                contentLength = 120L,
                bytesDownloaded = 120L,
            ),
        )
        assertFalse(
            canCopyProgressiveMp4FromCache(
                state = Download.STATE_COMPLETED,
                mimeType = MimeTypes.APPLICATION_M3U8,
                contentLength = 120L,
                bytesDownloaded = 120L,
            ),
        )
        assertFalse(
            canCopyProgressiveMp4FromCache(
                state = Download.STATE_COMPLETED,
                mimeType = MimeTypes.VIDEO_MP4,
                contentLength = 120L,
                bytesDownloaded = 119L,
            ),
        )
        assertFalse(
            canCopyProgressiveMp4FromCache(
                state = Download.STATE_COMPLETED,
                mimeType = MimeTypes.VIDEO_MP4,
                contentLength = -1L,
                bytesDownloaded = 120L,
            ),
        )
    }

    @Test
    fun publicVideoAndSubtitleCopiesUseTheDcimFolderTree() {
        assertEquals(
            "DCIM/RAVEN23/MOVIES",
            OfflineExportFileNames.publicRelativePath("RAVEN23/MOVIES"),
        )
        assertEquals(
            "DCIM/RAVEN23/ONE PIECE/SUBTITLE",
            OfflineExportFileNames.publicRelativePath("//RAVEN23//ONE PIECE/SUBTITLE//"),
        )
    }

    @Test
    fun playerReflectionTargetsStillExist() {
        val store = StreamDownloadStore::class.java
        assertEquals(
            Download::class.java,
            store.getMethod("getDownload", String::class.java).returnType,
        )
        assertEquals(
            CacheDataSource.Factory::class.java,
            store.getMethod(
                "readOnlyCacheFactory",
                DownloadRequest::class.java,
            ).returnType,
        )
    }
}
