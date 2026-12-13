import Toybox.Lang;
import ScaleHelper;

//! UI-free library helpers for playlist/track loading, orphan healing, and deletions.
module PlaybackLibrary {
    function loadKnownPlaylistNames(storage as StorageManager) as Dictionary {
        var savedPlaylists = storage.loadPlaylists() as Array;

        if (savedPlaylists.size() == 0) {
            var rc = storage.getPendingPlaylistResponseCode();
            if (rc == 200) {
                var ids = storage.getPendingPlaylistIds();
                var names = storage.getPendingPlaylistNames();
                if (ids != null && names != null) {
                    var idArray = ScaleHelper.splitString(ids, ",");
                    var nameArray = ScaleHelper.splitString(names, "|");
                    var min = idArray.size();
                    if (nameArray.size() < min) { min = nameArray.size(); }
                    for (var i = 0; i < min; i++) {
                        savedPlaylists.add(new JellyfinPlaylist(idArray[i], nameArray[i], 0));
                    }
                }
            }
        }

        // Build name lookup map for all known playlists
        var playlistNameById = {};
        for (var k = 0; k < savedPlaylists.size(); k++) {
            var sp = savedPlaylists[k] as JellyfinPlaylist;
            if (sp.id != null && sp.id.length() > 0 && sp.name != null && sp.name.length() > 0) {
                playlistNameById[sp.id] = sp.name;
            }
        }
        var pIds = storage.getPendingPlaylistIds();
        var pNames = storage.getPendingPlaylistNames();
        if (pIds != null && pNames != null) {
            var idParts = ScaleHelper.splitString(pIds, ",");
            var nameParts = ScaleHelper.splitString(pNames, "|");
            var minP = idParts.size() < nameParts.size() ? idParts.size() : nameParts.size();
            for (var p = 0; p < minP; p++) {
                var pid = idParts[p] as String;
                if (playlistNameById[pid] == null) {
                    playlistNameById[pid] = nameParts[p] as String;
                }
            }
        }

        return {
            "savedPlaylists" => savedPlaylists,
            "nameById" => playlistNameById
        };
    }

    function buildPlaylistEntriesAndClamp(
        storage as StorageManager,
        uniqueIds as Array,
        countsById as Dictionary,
        playlistNameById as Dictionary
    ) as Array {
        var playlists = [];
        for (var u = 0; u < uniqueIds.size(); u++) {
            var uid = uniqueIds[u] as String;
            var name = playlistNameById[uid] as String?;
            if (name == null || name.length() == 0) {
                name = getApp().isPodcastMode() ? "Podcasts" : "Playlist";
            }
            var cnt = countsById[uid] as Number?;
            playlists.add({
                "id" => uid,
                "name" => name,
                "trackCount" => cnt != null ? cnt : 0
            });
        }

        var selectedIdx = storage.getPlaybackPlaylistSelection();
        if (playlists.size() == 0) {
            if (selectedIdx != 0) {
                storage.savePlaybackPlaylistSelection(0);
            }
        } else if (selectedIdx >= playlists.size()) {
            storage.savePlaybackPlaylistSelection(playlists.size() - 1);
        }

        return playlists;
    }

    //! Low-memory variant that summarizes playlists by scanning track chunks without instantiating tracks.
    function loadPlaylistsSummaryAndHeal(storage as StorageManager) as Array {
        var meta = loadKnownPlaylistNames(storage);
        var savedPlaylists = meta["savedPlaylists"] as Array;
        var playlistNameById = meta["nameById"] as Dictionary;

        var summary = storage.scanSyncedPlaylistSummary();
        var uniqueIds = summary["uniqueIds"] as Array;
        var countsById = summary["countsById"] as Dictionary;
        var totalTracks = summary["totalTracks"] as Number;
        var orphanCount = summary["orphanCount"] as Number;

        if (orphanCount > 0 && totalTracks > 0) {
            var fallbackId = null as String?;
            if (uniqueIds.size() == 1) {
                fallbackId = uniqueIds[0] as String;
            } else if (uniqueIds.size() == 0) {
                var syncState = storage.loadSyncState();
                if (syncState.selectedPlaylistIds.size() == 1) {
                    fallbackId = syncState.selectedPlaylistIds[0] as String;
                } else if (savedPlaylists.size() == 1) {
                    fallbackId = (savedPlaylists[0] as JellyfinPlaylist).id;
                }
            }
            if (fallbackId != null && storage.healOrphanPlaylistIds(fallbackId)) {
                var existingCnt = countsById[fallbackId] as Number?;
                countsById[fallbackId] = (existingCnt != null ? existingCnt : 0) + orphanCount;
                var found = false;
                for (var u = 0; u < uniqueIds.size(); u++) {
                    if ((uniqueIds[u] as String).equals(fallbackId)) {
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    uniqueIds.add(fallbackId);
                }
            }
        }

        return buildPlaylistEntriesAndClamp(storage, uniqueIds, countsById, playlistNameById);
    }

    //! Loads synced tracks, resolves playlist names from saved/pending caches,
    //! heals tracks with missing or '0' playlistId when a unique fallback exists,
    //! and returns { "playlists" => Array<Dictionary>, "tracks" => Array }.
    function loadPlaylistsAndHeal(storage as StorageManager) as Dictionary {
        var tracks = storage.loadSyncedTracks();
        var meta = loadKnownPlaylistNames(storage);
        var savedPlaylists = meta["savedPlaylists"] as Array;
        var playlistNameById = meta["nameById"] as Dictionary;

        // Collect all distinct playlist IDs that have downloaded tracks
        var uniqueIds = [];
        var seenIds = {};
        for (var i = 0; i < tracks.size(); i++) {
            var item = tracks[i];
            var pid = getTrackPlaylistId(item);
            if (pid != null && pid.length() > 0 && !pid.equals("0")) {
                if (seenIds[pid] == null) {
                    seenIds[pid] = true;
                    uniqueIds.add(pid);
                }
            }
        }

        // Heal orphaned tracks when a single dominant or fallback playlist ID is known
        var hasOrphanChanges = false;
        if (tracks.size() > 0) {
            var fallbackId = null;
            if (uniqueIds.size() == 1) {
                fallbackId = uniqueIds[0] as String;
            } else if (uniqueIds.size() == 0) {
                var syncState = storage.loadSyncState();
                if (syncState.selectedPlaylistIds.size() == 1) {
                    fallbackId = syncState.selectedPlaylistIds[0] as String;
                } else if (savedPlaylists.size() == 1) {
                    fallbackId = (savedPlaylists[0] as JellyfinPlaylist).id;
                }
            }

            if (fallbackId != null) {
                for (var i = 0; i < tracks.size(); i++) {
                    var item = tracks[i];
                    if (item instanceof JellyfinTrack) {
                        var track = item as JellyfinTrack;
                        if (track.playlistId == null || track.playlistId.length() == 0 || track.playlistId.equals("0")) {
                            track.playlistId = fallbackId;
                            hasOrphanChanges = true;
                        }
                    } else if (item instanceof Dictionary) {
                        var dict = item as Dictionary;
                        var pVal = dict["playlistId"] as String?;
                        if (pVal == null || pVal.length() == 0 || pVal.equals("0")) {
                            dict["playlistId"] = fallbackId;
                            hasOrphanChanges = true;
                        }
                    }
                }
                if (seenIds[fallbackId] == null) {
                    seenIds[fallbackId] = true;
                    uniqueIds.add(fallbackId);
                }
            }
        }

        if (hasOrphanChanges) {
            storage.saveSyncedTracks(tracks);
        }

        // Count tracks per playlist
        var countsById = {};
        for (var i = 0; i < tracks.size(); i++) {
            var pid = getTrackPlaylistId(tracks[i]);
            if (pid != null && pid.length() > 0) {
                var cur = countsById[pid] as Number?;
                countsById[pid] = cur != null ? (cur + 1) : 1;
            }
        }

        // Build playlists list containing every playlist that has tracks
        var playlists = buildPlaylistEntriesAndClamp(storage, uniqueIds, countsById, playlistNameById);

        return {
            "playlists" => playlists,
            "tracks" => tracks
        };
    }

    function getTrackPlaylistId(item) as String? {
        if (item instanceof JellyfinTrack) {
            return (item as JellyfinTrack).playlistId;
        }
        if (item instanceof Dictionary) {
            return (item as Dictionary)["playlistId"] as String?;
        }
        return null;
    }

    function getTracksForPlaylist(tracks as Array, playlistId as String?) as Array {
        var filtered = [];
        for (var i = 0; i < tracks.size(); i++) {
            var item = tracks[i];
            var tPid = getTrackPlaylistId(item);
            if (playlistId == null || (tPid != null && tPid.equals(playlistId))) {
                filtered.add(item);
            }
        }
        return filtered;
    }

    function removePlaylist(storage as StorageManager, playlistId as String) as Boolean {
        if (playlistId.length() == 0) {
            return false;
        }
        var syncState = storage.loadSyncState();
        syncState.removePlaylist(playlistId);
        storage.saveSyncState(syncState);

        var tracks = storage.loadSyncedTracks();
        var remaining = [];
        var toDeleteNames = [];
        for (var i = 0; i < tracks.size(); i++) {
            var track = tracks[i] as JellyfinTrack;
            if (track.playlistId == null || !track.playlistId.equals(playlistId)) {
                remaining.add(track);
            } else {
                toDeleteNames.add(track.name);
            }
        }

        // Only purge cached audio if no remaining playlist row still references that title
        var keepNames = {};
        for (var r = 0; r < remaining.size(); r++) {
            var rt = remaining[r] as JellyfinTrack;
            if (rt.name != null) {
                keepNames[rt.name] = true;
            }
        }
        for (var d = 0; d < toDeleteNames.size(); d++) {
            var tName = toDeleteNames[d] as String;
            if (keepNames[tName] == null) {
                storage.deleteCachedItemByTitle(tName);
            }
        }

        storage.saveSyncedTracks(remaining);
        storage.savePlaybackTrackSelection(0);
        getApp().bumpLibraryRevision();
        return true;
    }

    function removeTrackAt(storage as StorageManager, playlistId as String?, filteredIdx as Number) as Boolean {
        var tracks = storage.loadSyncedTracks();
        var filtered = getTracksForPlaylist(tracks, playlistId);
        if (filteredIdx < 0 || filteredIdx >= filtered.size()) {
            return false;
        }

        var targetTrack = filtered[filteredIdx] as JellyfinTrack;
        var targetId = targetTrack.id != null ? targetTrack.id.toString() : "";
        var remaining = [];
        var removedOne = false;
        var stillUsedElsewhere = false;

        for (var i = 0; i < tracks.size(); i++) {
            var t = tracks[i] as JellyfinTrack;
            var tId = t.id != null ? t.id.toString() : "";
            var matchesId = targetId.length() > 0 && tId.equals(targetId);
            var matchesPlaylist = (playlistId == null) || (t.playlistId != null && t.playlistId.equals(playlistId));
            if (!removedOne && matchesId && matchesPlaylist) {
                removedOne = true;
            } else {
                remaining.add(t);
                if (t.name != null && t.name.equals(targetTrack.name)) {
                    stillUsedElsewhere = true;
                }
            }
        }

        if (!stillUsedElsewhere && targetTrack.name != null) {
            storage.deleteCachedItemByTitle(targetTrack.name);
        }

        storage.saveSyncedTracks(remaining);

        var newIdx = filteredIdx;
        if (newIdx >= filtered.size() - 1 && filtered.size() > 1) {
            newIdx = filtered.size() - 2;
        } else if (filtered.size() <= 1) {
            newIdx = 0;
        }
        storage.savePlaybackTrackSelection(newIdx);
        getApp().bumpLibraryRevision();
        return true;
    }

    function clearDownloads(storage as StorageManager) as Void {
        storage.clearDownloads();
        getApp().bumpLibraryRevision();
    }

    function formatDuration(seconds as Number) as String {
        if (seconds <= 0) {
            return "";
        }
        var mins = seconds / 60;
        var secs = seconds % 60;
        return mins + ":" + (secs < 10 ? "0" + secs : secs.toString());
    }
}
