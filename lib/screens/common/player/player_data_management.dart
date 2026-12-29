import 'package:better_player_plus/better_player_plus.dart';
import 'package:raven23/models/movie_stream_metadata.dart';
import 'package:raven23/models/tv_stream_metadata.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../catalog/up_next.dart';
import '../../../constants/app_constants.dart';
import '../../../controllers/recently_watched_database_controller.dart';
import '../../../functions/function.dart';
import '../../../models/recently_watched.dart';
import '../../../provider/recently_watched_provider.dart';

int? offlinePlaybackResumePositionSeconds({
  required int? savedElapsedSeconds,
  required int durationSeconds,
}) {
  final saved = savedElapsedSeconds;
  if (saved == null || saved < 5 || durationSeconds <= 0) return null;
  final maximum = (durationSeconds * 0.85).floor().clamp(0, durationSeconds - 5);
  if (saved > maximum) return null;
  return saved;
}

class PlayerDataManagement {
  PlayerDataManagement({
    RecentlyWatchedMoviesController? recentlyWatchedMoviesController,
    RecentlyWatchedEpisodeController? recentlyWatchedEpisodeController,
  }) : recentlyWatchedMoviesController =
           recentlyWatchedMoviesController ?? RecentlyWatchedMoviesController(),
       recentlyWatchedEpisodeController =
           recentlyWatchedEpisodeController ??
           RecentlyWatchedEpisodeController();

  final RecentlyWatchedMoviesController recentlyWatchedMoviesController;
  final RecentlyWatchedEpisodeController recentlyWatchedEpisodeController;

  Future<int?> savedMovieElapsedSeconds(int movieId) async {
    if (movieId <= 0) return null;
    try {
      final rows = await recentlyWatchedMoviesController.getRecentMovieList();
      for (final row in rows) {
        if (row.id == movieId && !row.isDeleted) {
          final elapsed = row.elapsed;
          if (elapsed != null && elapsed > 0) return elapsed;
          return null;
        }
      }
    } catch (_) {
      // Resume is best-effort; a database read failure must not block playback.
    }
    return null;
  }

  Future<int?> savedEpisodeElapsedSeconds({
    required int seriesId,
    required int seasonNumber,
    required int episodeNumber,
  }) async {
    if (seriesId <= 0 || seasonNumber < 0 || episodeNumber <= 0) return null;
    try {
      final rows = await recentlyWatchedEpisodeController.getEpisodeList();
      final matching = rows.where(
        (row) =>
            !row.isDeleted &&
            row.seriesId == seriesId &&
            row.seasonNum == seasonNumber &&
            row.episodeNum == episodeNumber &&
            (row.elapsed ?? 0) > 0,
      );
      RecentEpisode? newest;
      for (final row in matching) {
        if (newest == null || row.updatedAtUtc > newest.updatedAtUtc) {
          newest = row;
        }
      }
      return newest?.elapsed;
    } catch (_) {
      // Resume is best-effort; a database read failure must not block playback.
    }
    return null;
  }

  Future<void> insertRecentMovieData({
    required BuildContext context,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required MovieStreamMetadata movieMetadata,
  }) async {
    if (!context.mounted || duration <= 0) return;
    final video = betterPlayerController.videoPlayerController?.value;
    if (video == null || !video.initialized) return;

    // Capture everything before yielding: exiting can unmount the route and
    // dispose the player while the database is still working.
    final prv = context.read<RecentProvider>();
    final elapsed = video.position.inSeconds;

    int remaining = duration - elapsed;
    String dt = DateTime.now().toString();

    RecentMovie rMov = RecentMovie(
      dateTime: dt,
      elapsed: elapsed,
      id: movieMetadata.movieId ?? 0,
      posterPath: movieMetadata.posterPath ?? '',
      releaseYear: movieMetadata.releaseYear ?? 0,
      remaining: remaining,
      title: movieMetadata.movieName ?? '',
      backdropPath: movieMetadata.backdropPath ?? movieMetadata.posterPath ?? '',
    );

    double percentage = (elapsed / duration) * 100;
    final isBookmarked = await recentlyWatchedMoviesController.contain(
      rMov.id!,
    );

    // If completion is > 85%, remove from recents (if exists) and don't add
    if (percentage > 85) {
      if (isBookmarked) {
        await prv.deleteMovie(rMov.id!);
      }
      // Don't add to recents if already completed
    } else {
      // If completion <= 85%, add or update
      if (!isBookmarked) {
        await prv.addMovie(rMov);
      } else {
        await prv.updateMovie(rMov, rMov.id!);
      }
    }
  }

  Future<void> insertRecentEpisodeData({
    required BuildContext context,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required TVStreamMetadata tvMetadata,
  }) async {
    if (!context.mounted || duration <= 0) return;
    final video = betterPlayerController.videoPlayerController?.value;
    if (video == null || !video.initialized) return;

    final prv = context.read<RecentProvider>();
    final elapsed = video.position.inSeconds;

    int remaining = duration - elapsed;
    String dt = DateTime.now().toString();

    String? backdropPath = tvMetadata.backdropPath;
    if (backdropPath == null) {
      for (final episode
          in tvMetadata.seasonEpisodes ?? const <EpisodeMetadata>[]) {
        if (episode.episodeId == tvMetadata.episodeId) {
          backdropPath = episode.stillPath;
          break;
        }
      }
    }

    RecentEpisode rEpisode = RecentEpisode(
      dateTime: dt,
      elapsed: elapsed,
      id: tvMetadata.episodeId ?? tvMetadata.episodeNumber ?? 0,
      posterPath: tvMetadata.posterPath ?? '',
      backdropPath: backdropPath ?? tvMetadata.posterPath,
      remaining: remaining,
      seriesName: tvMetadata.seriesName ?? '',
      episodeName: tvMetadata.episodeName ?? '',
      episodeNum: tvMetadata.episodeNumber ?? 0,
      seasonNum: tvMetadata.seasonNumber ?? 0,
      seriesId: tvMetadata.tvId ?? 0,
      isAnime: tvMetadata.isAnime,
    );

    double percentage = (elapsed / duration) * 100;
    final next = percentage > 85 ? UpNext.after(tvMetadata) : null;
    final isBookmarked = await recentlyWatchedEpisodeController.contain(
      rEpisode.id!,
    );

    // If completion is > 85%, remove from recents (if exists) and don't add
    if (percentage > 85) {
      if (isBookmarked) {
        await prv.deleteEpisode(
          rEpisode.id!,
          rEpisode.episodeNum!,
          rEpisode.seasonNum!,
        );
      }
      // Keep the series in Continue Watching, one episode on; a series with
      // nothing more to watch leaves it.
      next == null
          ? await prv.clearUpNext(rEpisode.seriesId!)
          : await prv.recordUpNext(next);
      // Don't add to recents if already completed
    } else {
      // If completion <= 85%, add or update
      if (!isBookmarked) {
        await prv.addEpisode(rEpisode);
      } else {
        await prv.updateEpisode(
          rEpisode,
          rEpisode.id!,
          rEpisode.episodeNum!,
          rEpisode.seasonNum!,
        );
      }
    }
  }

  /// Handles saving progress and analytics before switching to a new episode/movie
  Future<void> handleContentSwitch({
    required BuildContext context,
    required MediaType mediaType,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required int playbackDurationInSeconds,
    MovieStreamMetadata? movieMetadata,
    TVStreamMetadata? tvMetadata,
  }) async {
    // Save current playback progress
    if (mediaType == MediaType.movie) {
      await insertRecentMovieData(
        context: context,
        betterPlayerController: betterPlayerController,
        duration: duration,
        movieMetadata: movieMetadata!,
      );
    } else {
      await insertRecentEpisodeData(
        context: context,
        betterPlayerController: betterPlayerController,
        duration: duration,
        tvMetadata: tvMetadata!,
      );
    }

    // Send analytics for current viewing session
    updateAndLogTotalStreamingDuration(playbackDurationInSeconds);
  }
}
