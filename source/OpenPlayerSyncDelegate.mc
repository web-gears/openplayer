import Toybox.Communications;
import Toybox.Lang;
import Toybox.Media;
import Toybox.System;

(:background)
class OpenPlayerSyncDelegate extends Communications.SyncDelegate {
    private var _storage as StorageManager;
    private var _client as JellyfinClient;
    private var _pendingChunkCount as Number = 0;
    private var _currentChunkIdx as Number = 0;
    private var _currentChunkTracks as Array = [];
    private var _currentChunkPos as Number = 0;
    private var _currentTrack as Dictionary? = null;
    private var _localIds as Dictionary = {};
    private var _totalToDownload as Number = 0;
    private var _downloadedIndex as Number = 0;
    private var _lastSentProgress as Number = -1;
    private var _syncInProgress as Boolean = false;
    private var _retryCount as Number = 0;
    private var _failedTrackIds as Dictionary = {};
    private var _succeededCount as Number = 0;
    private var _failedCount as Number = 0;
    private var _lastErrorCode as Number = -1;
    private static const MAX_RETRY = 2;
    private static const MAX_TRACK_SIZE_BYTES = 52428800;

    function initialize() {
        SyncDelegate.initialize();
        _storage = new StorageManager();
        _client = new JellyfinClient(_storage);
        resetSyncState();
    }

    private function resetSyncState() as Void {
        _lastSentProgress = -1;
        _pendingChunkCount = 0;
        _currentChunkIdx = 0;
        _currentChunkTracks = [];
        _currentChunkPos = 0;
        _currentTrack = null;
        _localIds = {};
        _totalToDownload = 0;
        _downloadedIndex = 0;
        _syncInProgress = false;
        _retryCount = 0;
        _failedTrackIds = {};
        _succeededCount = 0;
        _failedCount = 0;
        _lastErrorCode = -1;
    }

    function onStartSync() as Void {
        if (_syncInProgress) {
            System.println("SYNC: onStartSync re-entry blocked");
            return;
        }
        resetSyncState();
        _syncInProgress = true;
        System.println("SYNC: onStartSync");
        var token = _storage.getAuthToken();
        if (token == null || token.length() == 0) {
            System.println("SYNC: no token, re-auth");
            _syncInProgress = false;
            _client.authenticateFromSettings(method(:onReAuthResult));
            return;
        }

        _pendingChunkCount = _storage.getPendingSyncChunkCount();
        System.println("SYNC: pending chunks=" + _pendingChunkCount);
        if (_pendingChunkCount == 0) {
            System.println("SYNC: no pending tracks");
            _storage.saveSyncProgressDict({
                "phase" => "complete",
                "percent" => 100,
                "current" => 0,
                "total" => 0
            });
            _syncInProgress = false;
            Communications.notifySyncComplete(null);
            return;
        }

        _localIds = _storage.loadSyncedTrackIds();
        _totalToDownload = _storage.countPendingTracksToDownload(_localIds, MAX_TRACK_SIZE_BYTES);
        System.println("SYNC: toDownload=" + _totalToDownload);

        _storage.saveSyncProgressDict({
            "phase" => "downloading",
            "percent" => 0,
            "current" => 0,
            "total" => _totalToDownload
        });

        if (_totalToDownload > 0) {
            downloadNextTrack();
        } else {
            System.println("SYNC: nothing to download, finalizing");
            finalizeSync();
        }
    }

    function onReAuthResult(responseCode as Number, data as Dictionary?) as Void {
        if (responseCode == 200) {
            _syncInProgress = false;
            onStartSync();
        } else {
            _storage.saveSyncProgressDict({
                "phase" => "error",
                "errorCode" => responseCode
            });
            _syncInProgress = false;
            _currentChunkTracks = [];
            _currentTrack = null;
            _localIds = {};
            Communications.notifySyncComplete("Auth failed");
        }
    }

    function downloadNextTrack() as Void {
        if (_storage.isCancelRequested()) {
            System.println("SYNC: cancel requested");
            _storage.clearCancelRequested();
            _storage.clearSyncProgress();
            _currentChunkTracks = [];
            _currentTrack = null;
            _localIds = {};
            _syncInProgress = false;
            Communications.notifySyncComplete(null);
            return;
        }

        var candidate = null as Dictionary?;
        while (true) {
            if (_currentChunkPos >= _currentChunkTracks.size()) {
                _currentChunkTracks = [];
                _currentChunkPos = 0;
                if (_currentChunkIdx >= _pendingChunkCount) {
                    break;
                }
                _currentChunkTracks = _storage.loadPendingSyncChunk(_currentChunkIdx);
                _currentChunkIdx++;
                continue;
            }
            var item = _currentChunkTracks[_currentChunkPos] as Dictionary?;
            _currentChunkPos++;
            if (item == null || item["serverId"] == null) {
                continue;
            }
            var tid = item["id"] != null ? item["id"].toString() : "";
            if (tid.length() > 0 && _localIds[tid] != null) {
                continue;
            }
            var dSize = getTrackValueNum(item, "downloadSize");
            if (dSize != null && dSize > MAX_TRACK_SIZE_BYTES) {
                System.println("SYNC: skipping oversized track " + dSize + " bytes");
                continue;
            }
            candidate = item;
            break;
        }

        if (candidate == null) {
            System.println("SYNC: all tracks downloaded, finalizing");
            finalizeSync();
            return;
        }

        _currentTrack = candidate;
        var denom = _totalToDownload > 0 ? _totalToDownload : 1;
        var progress = ((_downloadedIndex.toFloat() / denom) * 100).toNumber();
        if (progress > 99) {
            progress = 99;
        }

        _storage.saveSyncProgressDict({
            "current" => _downloadedIndex + 1,
            "total" => _totalToDownload,
            "phase" => "downloading",
            "percent" => progress
        });

        // Throttle on the size of the step, not on the value: per-track percentages
        // are rarely exact multiples of 5 (7 tracks: 0, 14, 28, 42...).
        if (_downloadedIndex == 0 || progress - _lastSentProgress >= 5) {
            _lastSentProgress = progress;
            Communications.notifySyncProgress(progress);
        }

        var dur = getTrackValueNum(candidate, "durationSeconds");
        var bitrate = _storage.getPreferredBitrate(dur);
        System.println("SYNC: downloading track " + (_downloadedIndex + 1) + "/" + _totalToDownload + " bitrate=" + bitrate);
        _retryCount = 0;
        _client.downloadAndSaveTrack(candidate["serverId"] as String, method(:onTrackDownloaded), bitrate);
    }

    private function getTrackValue(track, key as String) as String? {
        if (track instanceof JellyfinTrack) {
            var jt = track as JellyfinTrack;
            if (key.equals("name")) { return jt.name; }
            if (key.equals("artistName")) { return jt.artistName; }
            if (key.equals("albumName")) { return jt.albumName; }
            if (key.equals("id")) { return jt.id != null ? jt.id.toString() : null; }
            if (key.equals("downloadSize")) { return jt.downloadSize.toString(); }
            if (key.equals("durationSeconds")) { return jt.durationSeconds.toString(); }
            return null;
        }
        if (track instanceof Dictionary) {
            var dict = track as Dictionary;
            if (key.equals("name")) { return dict["name"] as String?; }
            if (key.equals("artistName")) { return dict["artistName"] as String?; }
            if (key.equals("albumName")) { return dict["albumName"] as String?; }
            if (key.equals("id")) { var v = dict["id"]; return v != null ? v.toString() : null; }
            if (key.equals("downloadSize")) { var v = dict["downloadSize"]; return v != null ? v.toString() : null; }
            if (key.equals("durationSeconds")) { var v = dict["durationSeconds"]; return v != null ? v.toString() : null; }
            if (key.equals("serverId")) { var v = dict["serverId"]; return v != null ? v.toString() : null; }
            if (key.equals("playlistId")) { var v = dict["playlistId"]; return v != null ? v.toString() : null; }
            return null;
        }
        return null;
    }

    private function getTrackValueNum(track, key as String) as Number? {
        var val = getTrackValue(track, key);
        if (val != null) { return val.toNumber(); }
        return null;
    }

    function onTrackDownloaded(responseCode as Number, data as Object?) as Void {
        if (!_syncInProgress || _currentTrack == null) {
            return;
        }
        var cachedDict = _currentTrack as Dictionary;
        System.println("SYNC: onTrackDownloaded rc=" + responseCode + " track=" + _downloadedIndex);
        if (responseCode != 200) {
            if (_retryCount < MAX_RETRY) {
                _retryCount++;
                System.println("SYNC: retry " + _retryCount + "/" + MAX_RETRY + " for track " + _downloadedIndex);
                if (cachedDict["serverId"] != null) {
                    var dur = getTrackValueNum(cachedDict, "durationSeconds");
                    var bitrate = _storage.getPreferredBitrate(dur);
                    _client.downloadAndSaveTrack(cachedDict["serverId"] as String, method(:onTrackDownloaded), bitrate);
                    return;
                }
            }
            System.println("SYNC: track download failed after retries, skipping");
            var fid = cachedDict["id"] != null ? cachedDict["id"].toString() : "";
            if (fid.length() > 0) {
                _failedTrackIds[fid] = true;
                _localIds[fid] = true;
            }
            _failedCount++;
            _lastErrorCode = responseCode;
        } else if (responseCode == 200 && data != null) {
            System.println("SYNC: track downloaded successfully");
            _retryCount = 0;
            _succeededCount++;
            var trackId = cachedDict["id"] != null ? cachedDict["id"].toString() : null;
            if (data instanceof Media.ContentRef) {
                var cRef = data as Media.ContentRef;
                var refId = cRef.getId();
                if (trackId != null && refId != null) {
                    Application.Storage.setValue("tr_" + trackId, refId.toString());
                }
                var contentObj = Media.getCachedContentObj(cRef);
                if (contentObj instanceof Media.Content) {
                    var metadata = new Media.ContentMetadata();
                    metadata.title = getTrackValue(cachedDict, "name");
                    metadata.artist = getTrackValue(cachedDict, "artistName");
                    metadata.album = getTrackValue(cachedDict, "albumName");
                    contentObj.setMetadata(metadata);
                }
            }
            _storage.upsertSyncedTrack(cachedDict);
            if (trackId != null && trackId.length() > 0) {
                _localIds[trackId] = true;
            }
        } else {
            var nullFid = cachedDict["id"] != null ? cachedDict["id"].toString() : "";
            if (nullFid.length() > 0) {
                _failedTrackIds[nullFid] = true;
                _localIds[nullFid] = true;
            }
            _failedCount++;
            _lastErrorCode = -400;
        }

        _downloadedIndex++;
        _currentTrack = null;
        downloadNextTrack();
    }

    function finalizeSync() as Void {
        var totalTracks = _succeededCount;
        var failedCount = _failedCount;
        var lastErrorCode = _lastErrorCode;
        _currentChunkTracks = [];
        _currentTrack = null;
        _localIds = {};

        try {
            var syncState = _storage.loadSyncState();
            _storage.reconcileSyncedTracksFromPending(syncState.selectedPlaylistIds, _failedTrackIds);
            _failedTrackIds = {};
            _storage.clearPendingSyncTracks();
            syncState.lastSyncTimestamp = System.getTimer();
            _storage.saveSyncState(syncState);
        } catch (ex) {
            _failedTrackIds = {};
            _storage.clearPendingSyncTracks();
        }

        var prevProgress = _storage.loadSyncProgressDict();
        var fetchError = prevProgress != null ? prevProgress["fetchError"] as String? : null;
        if (totalTracks == 0 && failedCount > 0) {
            _storage.saveSyncProgressDict({
                "current" => 0,
                "total" => 0,
                "failed" => failedCount,
                "errorCode" => lastErrorCode,
                "phase" => "error",
                "percent" => 100
            });
            Communications.notifySyncProgress(100);
            _syncInProgress = false;
            Communications.notifySyncComplete("Download failed (" + lastErrorCode + ")");
            return;
        }

        var progress = {
            "current" => totalTracks,
            "total" => totalTracks,
            "failed" => failedCount,
            "errorCode" => lastErrorCode,
            "phase" => "complete",
            "percent" => 100
        };
        if (fetchError != null) {
            progress["fetchError"] = fetchError;
        }
        _storage.saveSyncProgressDict(progress);

        Communications.notifySyncProgress(100);
        _syncInProgress = false;
        Communications.notifySyncComplete(null);
    }

    function isSyncNeeded() as Boolean {
        if (_syncInProgress) {
            return false;
        }
        if (!_storage.isConfigured()) {
            return false;
        }
        return _storage.hasPendingSyncTracks();
    }

    function onStopSync() as Void {
        var wasActive = _syncInProgress;
        _currentChunkTracks = [];
        _currentTrack = null;
        _localIds = {};
        _syncInProgress = false;
        var progress = _storage.loadSyncProgressDict();
        var phase = progress != null ? progress["phase"] as String? : null;
        var alreadyTerminal = (phase != null && (phase.equals("complete") || phase.equals("error")));
        if (!alreadyTerminal) {
            _storage.saveSyncProgressDict({
                "phase" => "cancelled"
            });
        }
        _storage.clearCancelRequested();
        Communications.cancelAllRequests();
        if (wasActive || !alreadyTerminal) {
            Communications.notifySyncComplete(null);
        }
    }
}
