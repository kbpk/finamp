import 'package:finamp/models/jellyfin_models.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import '../models/finamp_models.dart';
import '../models/jellyfin_models.dart' as jellyfin_models;
import 'downloads_service.dart';
import 'finamp_settings_helper.dart';
import 'finamp_user_helper.dart';
import 'jellyfin_api_helper.dart';
import 'queue_service.dart';

/// Just some functions to make talking to AudioService a bit neater.
class AudioServiceHelper {
  final _jellyfinApiHelper = GetIt.instance<JellyfinApiHelper>();
  final _queueService = GetIt.instance<QueueService>();
  final _isarDownloader = GetIt.instance<DownloadsService>();
  final _finampUserHelper = GetIt.instance<FinampUserHelper>();
  final audioServiceHelperLogger = Logger("AudioServiceHelper");

  /// Shuffles every track in the user's current view.
  Future<void> shuffleAll({required bool onlyShowFavorites, BaseItemDto? genreFilter}) async {
    List<jellyfin_models.BaseItemDto>? items;

    // Try Isar first (works both online and offline).
    // Online: includeMetadataOnly=true to get synced-but-not-downloaded tracks.
    // Offline: includeMetadataOnly=false (only playable downloaded tracks).
    final isarTracks = await _isarDownloader.getAllTracks(
      viewFilter: _finampUserHelper.currentUser?.currentView?.id,
      onlyFavorites: onlyShowFavorites,
      nullableViewFilters: FinampSettingsHelper.finampSettings.showDownloadsWithUnknownLibrary,
      includeMetadataOnly: !FinampSettingsHelper.finampSettings.isOffline,
    );
    items = isarTracks.map((e) => e.baseItem!).toList();

    // Genre filter applied in Dart (metadata-only tracks don't have info links)
    if (genreFilter != null) {
      items = items
          .where((item) => item.genreItems?.any((g) => g.id == genreFilter.id) == true)
          .toList();
    }

    // Fallback: if Isar is empty (sync not done yet), hit the API
    if (items.isEmpty && !FinampSettingsHelper.finampSettings.isOffline) {
      items = await _jellyfinApiHelper.getItems(
        parentItem: _finampUserHelper.currentUser!.currentView,
        includeItemTypes: "Audio",
        filters: onlyShowFavorites ? "IsFavorite" : null,
        sortBy: "Random",
        limit: QueueService.maxInitialQueueItems,
        genreFilter: genreFilter,
      );
    }

    if (items != null && items.isNotEmpty) {
      items.shuffle();

      QueueItemSource source = (genreFilter != null)
          ? QueueItemSource(
              type: QueueItemSourceType.genre,
              name: QueueItemSourceName(
                type: QueueItemSourceNameType.preTranslated,
                pretranslatedName: genreFilter.name,
              ),
              id: genreFilter.id,
              item: genreFilter,
            )
          : QueueItemSource.rawId(
              type: onlyShowFavorites ? QueueItemSourceType.favorites : QueueItemSourceType.allTracks,
              name: QueueItemSourceName(
                type: onlyShowFavorites ? QueueItemSourceNameType.yourLikes : QueueItemSourceNameType.shuffleAll,
              ),
              id: "shuffleAll",
            );

      await _queueService.startPlayback(items: items, source: source, order: FinampPlaybackOrder.shuffled);
    }
  }

  /// Start instant mix from item.
  Future<void> startInstantMixForItem(jellyfin_models.BaseItemDto item) async {
    List<jellyfin_models.BaseItemDto>? items;

    try {
      items = await _jellyfinApiHelper.getInstantMix(item);
      if (items != null) {
        await _queueService.startPlayback(
          items: items,
          source: QueueItemSource(
            type: switch (BaseItemDtoType.fromItem(item)) {
              BaseItemDtoType.track => QueueItemSourceType.trackMix,
              BaseItemDtoType.album => QueueItemSourceType.albumMix,
              BaseItemDtoType.artist => QueueItemSourceType.artistMix,
              BaseItemDtoType.genre => QueueItemSourceType.genreMix,
              _ => QueueItemSourceType.unknown,
            },
            name: QueueItemSourceName(
              type: item.name != null ? QueueItemSourceNameType.mix : QueueItemSourceNameType.instantMix,
              localizationParameter: item.name ?? "",
            ),
            id: item.id,
            item: item,
          ),
          // instant mixes should have their order determined by the server
          order: FinampPlaybackOrder.linear,
        );
      }
    } catch (e) {
      audioServiceHelperLogger.severe(e);
      return Future.error(e);
    }
  }

  /// Start instant mix from a selection of artists.
  Future<void> startInstantMixForArtists(List<BaseItemDto> artists) async {
    List<jellyfin_models.BaseItemDto>? items;

    try {
      items = await _jellyfinApiHelper.getArtistMix(artists.map((e) => e.id).toList());
      if (items != null) {
        await _queueService.startPlayback(
          items: items,
          source: QueueItemSource(
            type: QueueItemSourceType.artistMix,
            name: QueueItemSourceName(
              type: QueueItemSourceNameType.mix,
              localizationParameter: artists.map((e) => e.name).join(" & "),
            ),
            id: artists.first.id,
            item: artists.first,
          ),
          order: FinampPlaybackOrder
              .linear, // instant mixes should have their order determined by the server, especially to make sure the first item is the one that the mix is based off of
        );
        _jellyfinApiHelper.clearArtistMixBuilderList();
      }
    } catch (e) {
      audioServiceHelperLogger.severe(e);
      return Future.error(e);
    }
  }

  /// Start instant mix from a selection of albums.
  Future<void> startInstantMixForAlbums(List<BaseItemDto> albums) async {
    List<jellyfin_models.BaseItemDto>? items;

    try {
      items = await _jellyfinApiHelper.getAlbumMix(albums.map((e) => e.id).toList());
      if (items != null) {
        await _queueService.startPlayback(
          items: items,
          source: QueueItemSource(
            type: QueueItemSourceType.albumMix,
            name: QueueItemSourceName(
              type: QueueItemSourceNameType.mix,
              localizationParameter: albums.map((e) => e.name).join(" & "),
            ),
            id: albums.first.id,
            item: albums.first,
          ),
          order: FinampPlaybackOrder
              .linear, // instant mixes should have their order determined by the server, especially to make sure the first item is the one that the mix is based off of
        );
        _jellyfinApiHelper.clearAlbumMixBuilderList();
      }
    } catch (e) {
      audioServiceHelperLogger.severe(e);
      return Future.error(e);
    }
  }

  /// Start instant mix from a selection of genres.
  Future<void> startInstantMixForGenres(List<BaseItemDto> genres) async {
    List<jellyfin_models.BaseItemDto>? items;

    try {
      items = await _jellyfinApiHelper.getGenreMix(genres.map((e) => e.id).toList());
      if (items != null) {
        await _queueService.startPlayback(
          items: items,
          source: QueueItemSource(
            type: QueueItemSourceType.genreMix,
            name: QueueItemSourceName(
              type: QueueItemSourceNameType.mix,
              localizationParameter: genres.map((e) => e.name).join(" & "),
            ),
            id: genres.first.id,
            item: genres.first,
          ),
          order: FinampPlaybackOrder
              .linear, // instant mixes should have their order determined by the server, especially to make sure the first item is the one that the mix is based off of
        );
        _jellyfinApiHelper.clearAlbumMixBuilderList();
      }
    } catch (e) {
      audioServiceHelperLogger.severe(e);
      return Future.error(e);
    }
  }
}
