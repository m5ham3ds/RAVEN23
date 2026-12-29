package com.m5ham3ds.raven23.downloads

import java.util.Locale

internal data class NormalizedOfflineSubtitle(
    val extension: String,
    val content: String,
)

/**
 * Converts provider sidecars to a player-safe text format before they are
 * stored. ASS/SSA formatting overrides are not WebVTT cues and must be removed
 * rather than displayed as literal subtitle text.
 */
internal object OfflineSubtitleFormat {
    fun extension(requestedFormat: String?, sourceUrl: String): String {
        val format = declaredFormat(requestedFormat, sourceUrl)
        return when {
            format.contains("srt") || format.contains("subrip") -> "srt"
            format.contains("vtt") || format.contains("webvtt") -> "vtt"
            format.contains("ass") || format.contains("ssa") -> "vtt"
            else -> "vtt"
        }
    }

    fun normalizeForPlayback(
        content: String,
        requestedFormat: String?,
        sourceUrl: String,
    ): NormalizedOfflineSubtitle {
        val normalized = content.removePrefix("\uFEFF")
            .replace("\r\n", "\n")
            .replace('\r', '\n')
        require(normalized.isNotBlank()) { "Subtitle file is empty." }
        val targetExtension = extension(requestedFormat, sourceUrl)
        val format = declaredFormat(requestedFormat, sourceUrl)
        val trimmed = normalized.trimStart()

        if (trimmed.startsWith("WEBVTT", ignoreCase = true)) {
            require(trimmed.contains("-->")) { "WebVTT contains no subtitle cues." }
            return if (targetExtension == "srt") {
                NormalizedOfflineSubtitle("srt", webVttToSrt(normalized))
            } else {
                NormalizedOfflineSubtitle("vtt", normalized.trim() + "\n")
            }
        }

        if (format.contains("ass") || format.contains("ssa") ||
            (normalized.contains("[Events]", ignoreCase = true) &&
                Regex("^Dialogue:", RegexOption.MULTILINE).containsMatchIn(normalized))
        ) {
            return NormalizedOfflineSubtitle("vtt", assToWebVtt(normalized))
        }

        val hasSrtCues = Regex(
            """\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->\s*\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}""",
        ).containsMatchIn(normalized)
        if (format.contains("srt") || format.contains("subrip") || hasSrtCues) {
            return if (targetExtension == "srt") {
                NormalizedOfflineSubtitle("srt", normalized.trim() + "\n")
            } else {
                NormalizedOfflineSubtitle("vtt", srtToWebVtt(normalized))
            }
        }

        throw IllegalArgumentException("Unsupported or malformed offline subtitle format.")
    }

    fun displayName(rawName: String?, sourceUrl: String): String {
        fun basename(value: String): String = value
            .replace('\\', '/')
            .substringBefore('?')
            .substringBefore('#')
            .substringAfterLast('/')
            .trim()

        val raw = rawName.orEmpty().trim()
        val selected = if (raw.isNotEmpty()) basename(raw) else basename(sourceUrl)
        val clean = selected
            .replace(Regex("[\\r\\n\\t]+"), " ")
            .replace(Regex("(?i)\\.(?:srt|vtt|ass|ssa)$"), "")
            .trim()
        return clean.takeIf { it.isNotEmpty() && !it.contains("://") }
            ?.take(80)
            ?: "Subtitle"
    }

    private fun declaredFormat(requestedFormat: String?, sourceUrl: String): String {
        val requested = requestedFormat.orEmpty()
            .trim()
            .lowercase(Locale.ROOT)
            .removePrefix(".")
        if (requested.isNotEmpty() && requested != "auto" && requested != "unknown") {
            return requested
        }
        return sourceUrl
            .substringBefore('?')
            .substringBefore('#')
            .substringAfterLast('/')
            .substringAfterLast('.', "")
            .lowercase(Locale.ROOT)
    }

    private fun assToWebVtt(content: String): String {
        val lines = content.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        val eventsStart = lines.indexOfFirst { it.trim().equals("[Events]", ignoreCase = true) }
        require(eventsStart >= 0) { "ASS/SSA subtitle has no Events section." }

        var fields = emptyList<String>()
        for (line in lines.drop(eventsStart + 1)) {
            val trimmed = line.trim()
            if (trimmed.startsWith("[") && trimmed.endsWith("]")) break
            if (trimmed.startsWith("Format:", ignoreCase = true)) {
                fields = trimmed.substringAfter(':')
                    .split(',')
                    .map { it.trim().lowercase(Locale.ROOT) }
                break
            }
        }
        val startIndex = fields.indexOf("start")
        val endIndex = fields.indexOf("end")
        val textIndex = fields.indexOf("text")
        require(startIndex >= 0 && endIndex >= 0 && textIndex == fields.lastIndex) {
            "ASS/SSA subtitle has an unsupported Events format."
        }

        val cues = mutableListOf<String>()
        for (raw in lines.drop(eventsStart + 1)) {
            val line = raw.trimStart()
            if (!line.startsWith("Dialogue:", ignoreCase = true)) continue
            val values = line.substringAfter(':').trimStart().split(',', limit = fields.size)
            if (values.size != fields.size) continue
            val start = assTimeToWebVtt(values[startIndex]) ?: continue
            val end = assTimeToWebVtt(values[endIndex]) ?: continue
            val body = values[textIndex]
                .replace(Regex("\\{[^}]*}"), "")
                .replace("\\N", "\n")
                .replace("\\n", "\n")
                .replace("\\h", " ")
                .replace(Regex("\n{3,}"), "\n\n")
                .trim()
            if (body.isNotEmpty()) cues += "$start --> $end\n$body"
        }
        require(cues.isNotEmpty()) { "ASS/SSA subtitle contains no valid dialogue cues." }
        return "WEBVTT\n\n" + cues.joinToString("\n\n") + "\n"
    }

    private fun assTimeToWebVtt(raw: String): String? {
        val match = Regex("""^(\d+):(\d{1,2}):(\d{1,2})[.](\d{1,2})$""")
            .matchEntire(raw.trim()) ?: return null
        val hours = match.groupValues[1].padStart(2, '0')
        val minutes = match.groupValues[2].padStart(2, '0')
        val seconds = match.groupValues[3].padStart(2, '0')
        val milliseconds = match.groupValues[4].padEnd(3, '0').take(3)
        return "$hours:$minutes:$seconds.$milliseconds"
    }

    private fun srtToWebVtt(content: String): String {
        val timestamp = Regex(
            """(\d{1,2}:\d{2}:\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}:\d{2}:\d{2})[,.](\d{1,3})""",
        )
        val cues = mutableListOf<String>()
        for (block in content.replace("\r\n", "\n").replace('\r', '\n')
            .split(Regex("\n[ \\t]*\n"))
        ) {
            val lines = block.lines()
            val index = lines.indexOfFirst { timestamp.containsMatchIn(it) }
            if (index < 0) continue
            val timing = timestamp.find(lines[index]) ?: continue
            val start = timing.groupValues[1] + "." + timing.groupValues[2].padEnd(3, '0').take(3)
            val end = timing.groupValues[3] + "." + timing.groupValues[4].padEnd(3, '0').take(3)
            val body = lines.drop(index + 1).joinToString("\n").trim()
            if (body.isNotEmpty()) cues += "$start --> $end\n$body"
        }
        require(cues.isNotEmpty()) { "SRT subtitle contains no valid cues." }
        return "WEBVTT\n\n" + cues.joinToString("\n\n") + "\n"
    }

    fun webVttToSrt(content: String): String {
        val normalized = content
            .removePrefix("\uFEFF")
            .replace("\r\n", "\n")
            .replace('\r', '\n')
        require(normalized.trimStart().startsWith("WEBVTT", ignoreCase = true)) {
            "Selected SRT subtitle content is not valid WebVTT."
        }

        val body = normalized.substringAfter('\n', "")
        val blocks = body.split(Regex("\n[ \\t]*\n"))
        val timePattern = Regex(
            """^(?:(\d{2}):)?(\d{2}):(\d{2})\.(\d{3})\s*-->\s*(?:(\d{2}):)?(\d{2}):(\d{2})\.(\d{3})(?:\s+.*)?$""",
        )
        val cues = mutableListOf<String>()

        for (block in blocks) {
            val lines = block.lines()
            val timingIndex = lines.indexOfFirst { it.contains("-->") }
            if (timingIndex < 0) continue
            val timing = timePattern.matchEntire(lines[timingIndex].trim()) ?: continue
            val text = lines.drop(timingIndex + 1).joinToString("\n").trim()
            if (text.isEmpty()) continue

            val start = (timing.groupValues[1].ifEmpty { "00" }) + ":" +
                timing.groupValues[2] + ":" + timing.groupValues[3] + "," +
                timing.groupValues[4]
            val end = (timing.groupValues[5].ifEmpty { "00" }) + ":" +
                timing.groupValues[6] + ":" + timing.groupValues[7] + "," +
                timing.groupValues[8]
            cues += (cues.size + 1).toString() + "\n" +
                start + " --> " + end + "\n" + text
        }

        require(cues.isNotEmpty()) { "Selected subtitle contains no valid WebVTT cues." }
        return cues.joinToString("\n\n", postfix = "\n")
    }
}
