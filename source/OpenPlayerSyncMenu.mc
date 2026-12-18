import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.Communications;
import Toybox.System;
import Toybox.Timer;
import ScaleHelper;

class SyncFlowController {
    private var _storage as StorageManager;
    private var _client as JellyfinClient;
    private var _syncState as SyncState;

    private var _cancelled as Boolean = false;
    private var _playlistTimeoutTimer as Timer.Timer? = null;
    private var _playlistAuthRetried as Boolean = false;
    private var _playlistRetryCount as Number = 0;

    private var _progressBar as WatchUi.ProgressBar? = null;

    // Foreground track metadata fetch state
    private var _currentFetchPlaylistIdx as Number = 0;
    private var _currentFetchPageStart as Number = 0;
    private var _alreadySyncedIds as Dictionary = {};
    private var _pendingNewTrackCount as Number = 0;
    private var _fetchCancelled as Boolean = false;
    private var _fetchAwaitingResponse as Boolean = false;
    private var _fetchPollTimer as Timer.Timer? = null;
    private var _authRetried as Boolean = false;
    private var _trackRetryCount as Number = 0;

    // Background download polling state
    private var _downloadPollTimer as Timer.Timer? = null;
    private var _showPlaybackOnFinish as Boolean = false;
    private var _quickSync as Boolean = false;

    function initialize() {
        _storage = new StorageManager();
        _client = new JellyfinClient(_storage);
        _syncState = _storage.loadSyncState();
    }

    static function openSync(useFreshCache as Boolean, replaceCurrent as Boolean, showPlaybackOnFinish as Boolean) as Void {
        var ctrl = new SyncFlowController();
        ctrl.setShowPlaybackOnFinish(showPlaybackOnFinish);
        ctrl.start(useFreshCache, replaceCurrent);
    }

    static function openQuickSync(replaceCurrent as Boolean, showPlaybackOnFinish as Boolean) as Void {
        var ctrl = new SyncFlowController();
        ctrl.setShowPlaybackOnFinish(showPlaybackOnFinish);
        ctrl.startQuickSync(replaceCurrent);
    }

    function isQuickSync() as Boolean {
        return _quickSync;
    }

    function setShowPlaybackOnFinish(val as Boolean) as Void {
        _showPlaybackOnFinish = val;
    }

    function shouldShowPlaybackOnFinish() as Boolean {
        return _showPlaybackOnFinish;
    }

    private function showSyncScreen(view as WatchUi.Views, delegate as WatchUi.InputDelegates, replaceCurrent as Boolean) as Void {
        UiHelper.showScreen(view, delegate, replaceCurrent, _showPlaybackOnFinish);
    }

    function finishSyncView() as Void {
        if (_showPlaybackOnFinish) {
            OpenPlayerPlaybackMenu.switchToRoot();
        } else {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }

    function start(useFreshCache as Boolean, replaceCurrent as Boolean) as Void {
        _cancelled = false;
        _quickSync = false;
        if (!_storage.isConfigured()) {
            showSyncError(
                UiHelper.loadStr($.Rez.Strings.errorNotConfigured),
                -1,
                false,
                true,
                replaceCurrent
            );
            return;
        }

        if (useFreshCache && _storage.getPendingPlaylistResponseCode() == 200) {
            var cached = loadPlaylistsFallback();
            if (cached.size() > 0) {
                showPlaylistCheckboxMenu(cached, replaceCurrent);
                return;
            }
        }

        beginPlaylistFetch(replaceCurrent);
    }

    function startQuickSync(replaceCurrent as Boolean) as Void {
        _cancelled = false;
        _quickSync = true;
        if (!_storage.isConfigured()) {
            showSyncError(
                UiHelper.loadStr($.Rez.Strings.errorNotConfigured),
                -1,
                false,
                true,
                replaceCurrent
            );
            return;
        }

        _syncState = _storage.loadSyncState();
        if (_syncState.selectedPlaylistIds.size() == 0) {
            UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.errorSelectPlaylists));
            if (replaceCurrent) {
                finishSyncView();
            }
            return;
        }

        startForegroundTrackFetchWithReplace(replaceCurrent);
    }

    function beginPlaylistFetch(replaceCurrent as Boolean) as Void {
        _cancelled = false;
        _playlistAuthRetried = false;
        _playlistRetryCount = 0;

        _progressBar = new WatchUi.ProgressBar(UiHelper.loadStr($.Rez.Strings.loadingMessage), null);
        showSyncScreen(
            _progressBar,
            new SyncProgressBackDelegate(method(:cancelPlaylistLoad)),
            replaceCurrent
        );

        _client.getPlaylists(method(:onPlaylistsLoaded));
        startPlaylistTimeout();
    }

    private function startPlaylistTimeout() as Void {
        stopPlaylistTimeout();
        _playlistTimeoutTimer = new Timer.Timer();
        (_playlistTimeoutTimer as Timer.Timer).start(method(:onPlaylistTimeout), 20000, false);
    }

    private function stopPlaylistTimeout() as Void {
        if (_playlistTimeoutTimer != null) {
            (_playlistTimeoutTimer as Timer.Timer).stop();
            _playlistTimeoutTimer = null;
        }
    }

    function onPlaylistTimeout() as Void {
        _playlistTimeoutTimer = null;
        if (_cancelled) {
            return;
        }
        _storage.savePendingPlaylistResponseCode(0);
        _progressBar = null;
        var hasCached = loadPlaylistsFallback().size() > 0;
        showSyncError(networkErrorText(0), 0, hasCached, false, true);
    }

    function cancelPlaylistLoad() as Void {
        _cancelled = true;
        stopPlaylistTimeout();
        _client.cancelPendingRequests();
        _progressBar = null;
        finishSyncView();
    }

    function onPlaylistsLoaded(responseCode as Number, data as Dictionary?) as Void {
        stopPlaylistTimeout();
        if (_cancelled) {
            return;
        }

        var recoverable = (responseCode == 401 || responseCode == -400 || responseCode == 0);
        if (recoverable && !_playlistAuthRetried && _storage.isConfigured()) {
            _playlistAuthRetried = true;
            _client.authenticateFromSettings(method(:onPlaylistReAuthResult));
            return;
        }
        if (recoverable && _playlistRetryCount < 1) {
            _playlistRetryCount++;
            _client.getPlaylists(method(:onPlaylistsLoaded));
            startPlaylistTimeout();
            return;
        }

        if (responseCode == 200 && data != null) {
            var items = data["Items"] as Array?;
            if (items != null) {
                var ids = "";
                var names = "";
                var newPlaylists = [];
                for (var i = 0; i < items.size(); i++) {
                    var item = items[i] as Dictionary;
                    var id = item["Id"] as String?;
                    var name = item["Name"] as String?;
                    var childCount = item["ChildCount"] as Number?;
                    if (id != null && name != null) {
                        if (newPlaylists.size() > 0) {
                            ids = ids + ",";
                            names = names + "|";
                        }
                        ids = ids + id;
                        names = names + name;
                        var cntVal = childCount != null ? childCount : 0;
                        newPlaylists.add(new JellyfinPlaylist(id, name, cntVal));
                    }
                }
                _storage.savePendingPlaylistIds(ids);
                _storage.savePendingPlaylistNames(names);
                _storage.savePendingPlaylistResponseCode(200);
                _storage.savePlaylists(newPlaylists);
                _progressBar = null;

                if (newPlaylists.size() == 0) {
                    showSyncError(
                        UiHelper.loadStr($.Rez.Strings.noPlaylistsMessage),
                        -1,
                        false,
                        false,
                        true
                    );
                    return;
                }
                showPlaylistCheckboxMenu(newPlaylists, true);
                return;
            }
        }

        _storage.savePendingPlaylistResponseCode(responseCode);
        _progressBar = null;
        var hasCached = loadPlaylistsFallback().size() > 0;
        showSyncError(networkErrorText(responseCode), responseCode, hasCached, false, true);
    }

    function onPlaylistReAuthResult(responseCode as Number, data as Dictionary?) as Void {
        stopPlaylistTimeout();
        if (_cancelled) {
            return;
        }
        _playlistRetryCount = 0;
        _playlistAuthRetried = true;
        if (responseCode == 200) {
            _client.getPlaylists(method(:onPlaylistsLoaded));
            startPlaylistTimeout();
        } else {
            _storage.savePendingPlaylistResponseCode(responseCode);
            _progressBar = null;
            var hasCached = loadPlaylistsFallback().size() > 0;
            showSyncError(networkErrorText(responseCode), responseCode, hasCached, false, true);
        }
    }

    function loadPlaylistsFallback() as Array {
        var playlists = _storage.loadPlaylists();
        if (playlists.size() == 0) {
            var rc = _storage.getPendingPlaylistResponseCode();
            if (rc == 200) {
                var ids = _storage.getPendingPlaylistIds();
                var names = _storage.getPendingPlaylistNames();
                if (ids != null && names != null) {
                    var idArray = ScaleHelper.splitString(ids, ",");
                    var nameArray = ScaleHelper.splitString(names, "|");
                    var min = idArray.size() < nameArray.size() ? idArray.size() : nameArray.size();
                    for (var i = 0; i < min; i++) {
                        playlists.add(new JellyfinPlaylist(idArray[i], nameArray[i], 0));
                    }
                }
            }
        }
        return playlists;
    }

    function showPlaylistCheckboxMenu(playlists as Array, replaceCurrent as Boolean) as Void {
        var syncedCounts = _storage.getSyncedTrackCountsByPlaylist();

        _syncState = _storage.loadSyncState();
        var menu = new WatchUi.CheckboxMenu({
            :title => UiHelper.loadStr($.Rez.Strings.labelSyncPlaylists)
        });
        var notSyncedStr = UiHelper.loadStr($.Rez.Strings.labelNotSynced);
        var syncedFmt = UiHelper.loadStr($.Rez.Strings.labelSyncedCount);
        var draftIds = [];

        for (var j = 0; j < playlists.size(); j++) {
            var pl = playlists[j] as JellyfinPlaylist;
            var isChecked = _syncState.isPlaylistSelected(pl.id);
            if (isChecked) {
                draftIds.add(pl.id);
            }
            var cnt = syncedCounts[pl.id] as Number?;
            var sub = (cnt != null && cnt > 0)
                ? Lang.format(syncedFmt, [cnt.toString()])
                : notSyncedStr;
            menu.addItem(new WatchUi.CheckboxMenuItem(pl.name, sub, pl.id, isChecked, null));
        }

        showSyncScreen(
            menu,
            new SyncCheckboxDelegate(self, _storage, draftIds),
            replaceCurrent
        );
    }

    function showSyncError(
        msg as String,
        rc as Number,
        allowCached as Boolean,
        isFetchStage as Boolean,
        replaceCurrent as Boolean
    ) as Void {
        var menu = new WatchUi.Menu2({:title => UiHelper.loadStr($.Rez.Strings.labelError)});
        var subMsg = rc != -1 ? (msg + " (" + rc + ")") : msg;
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.labelRetry),
            subMsg,
            isFetchStage ? :retry_fetch : :retry_playlists,
            null
        ));
        if (allowCached) {
            menu.addItem(new WatchUi.MenuItem(
                UiHelper.loadStr($.Rez.Strings.labelUseCached),
                null,
                :use_cached,
                null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.labelSettings),
            null,
            :settings,
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.labelBack),
            null,
            :back,
            null
        ));

        showSyncScreen(
            menu,
            new SyncErrorMenuDelegate(self),
            replaceCurrent
        );
    }

    function startForegroundTrackFetch() as Void {
        startForegroundTrackFetchWithReplace(true);
    }

    function startForegroundTrackFetchWithReplace(replaceCurrent as Boolean) as Void {
        _syncState = _storage.loadSyncState();
        var count = _syncState.selectedPlaylistIds.size();
        if (count == 0) {
            UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.errorSelectPlaylists));
            return;
        }

        _currentFetchPlaylistIdx = 0;
        _currentFetchPageStart = 0;
        _pendingNewTrackCount = 0;

        _alreadySyncedIds = _storage.loadSyncedTrackIds();

        _storage.initPendingSyncTracks();
        _storage.saveCancelRequested(false);
        _fetchCancelled = false;
        _authRetried = false;
        _trackRetryCount = 0;

        _progressBar = new WatchUi.ProgressBar(
            UiHelper.loadStr($.Rez.Strings.labelFetchingTracks),
            null
        );
        showSyncScreen(
            _progressBar,
            new SyncProgressBackDelegate(method(:cancelForegroundFetch)),
            replaceCurrent
        );

        startForegroundPoll();
    }

    function isWifiAvailable() as Boolean {
        var settings = System.getDeviceSettings();
        if (!(settings has :connectionInfo)) {
            return true;
        }
        var info = settings.connectionInfo;
        var wifi = info[:wifi];
        if (wifi == null) {
            return true;
        }
        return wifi.state == System.CONNECTION_STATE_CONNECTED;
    }

    function hasPhoneChannel() as Boolean {
        return System.getDeviceSettings().connectionAvailable;
    }

    private function startForegroundPoll() as Void {
        stopForegroundPoll();
        _fetchAwaitingResponse = false;
        _fetchCancelled = false;
        _fetchPollTimer = new Timer.Timer();
        (_fetchPollTimer as Timer.Timer).start(method(:onForegroundPollTick), 100, true);
        onForegroundPollTick();
    }

    private function stopForegroundPoll() as Void {
        if (_fetchPollTimer != null) {
            (_fetchPollTimer as Timer.Timer).stop();
            _fetchPollTimer = null;
        }
    }

    function onForegroundPollTick() as Void {
        if (_fetchCancelled) {
            stopForegroundPoll();
            return;
        }
        if (_fetchAwaitingResponse) {
            return;
        }
        if (_storage.isCancelRequested()) {
            _storage.clearCancelRequested();
            cancelForegroundFetchInternal();
            return;
        }
        _fetchAwaitingResponse = true;
        fetchNextForegroundBatch();
    }

    function fetchNextForegroundBatch() as Void {
        var ids = _syncState.selectedPlaylistIds;
        if (_currentFetchPlaylistIdx >= ids.size()) {
            stopForegroundPoll();
            onAllForegroundTracksFetched();
            return;
        }
        if (!isWifiAvailable() && !hasPhoneChannel()) {
            stopForegroundPoll();
            _storage.clearPendingSyncTracks();
            _fetchCancelled = true;
            _progressBar = null;
            showSyncError(
                UiHelper.loadStr($.Rez.Strings.labelWifiNotConnected),
                -300,
                false,
                true,
                true
            );
            return;
        }
        var pid = ids[_currentFetchPlaylistIdx] as String;
        _client.getPlaylistTracks(
            pid,
            _currentFetchPageStart,
            method(:onForegroundTracksFetched)
        );
    }

    private function cancelForegroundFetchInternal() as Void {
        _fetchCancelled = true;
        stopForegroundPoll();
        _client.cancelPendingRequests();
        _storage.clearPendingSyncTracks();
        _progressBar = null;
    }

    function cancelForegroundFetch() as Void {
        cancelForegroundFetchInternal();
        finishSyncView();
    }

    function onForegroundTracksFetched(rc as Number, tracks as Array, pageStart as Number) as Void {
        if (rc == 200 && tracks != null) {
            var toPersist = [];
            for (var i = 0; i < tracks.size(); i++) {
                var t = tracks[i] as JellyfinTrack;
                if (t != null) {
                    var dict = {
                        "id" => t.id,
                        "serverId" => t.serverId,
                        "name" => t.name,
                        "albumName" => t.albumName,
                        "artistName" => t.artistName,
                        "durationSeconds" => t.durationSeconds,
                        "downloadSize" => t.downloadSize,
                        "playlistId" => t.playlistId
                    };
                    toPersist.add(dict);
                    var idStr = t.id != null ? t.id.toString() : "";
                    if (_alreadySyncedIds[idStr] == null) {
                        _pendingNewTrackCount++;
                    }
                }
            }
            _storage.appendPendingSyncTracks(toPersist);
            toPersist = [];

            if (_fetchCancelled || _storage.isCancelRequested()) {
                _storage.clearCancelRequested();
                cancelForegroundFetchInternal();
                return;
            }

            if (tracks.size() >= 5) {
                _currentFetchPageStart += tracks.size();
                _fetchAwaitingResponse = false;
                return;
            }
        } else {
            if (_fetchCancelled || _storage.isCancelRequested()) {
                _storage.clearCancelRequested();
                cancelForegroundFetchInternal();
                return;
            }
            var recoverable = (rc == 401 || rc == -400 || rc == 0);
            if (recoverable && !_authRetried) {
                _authRetried = true;
                _client.authenticateFromSettings(method(:onTrackReAuthResult));
                return;
            }
            if (recoverable && _trackRetryCount < 2) {
                _trackRetryCount++;
                _fetchAwaitingResponse = false;
                if (_fetchPollTimer != null) {
                    onForegroundPollTick();
                } else {
                    startForegroundPoll();
                }
                return;
            }
            stopForegroundPoll();
            _storage.clearPendingSyncTracks();
            _fetchCancelled = true;
            _progressBar = null;
            var fetchMsg = rc == -300
                ? networkErrorText(-300)
                : UiHelper.loadStr($.Rez.Strings.labelCouldNotReadTracks);
            showSyncError(fetchMsg, rc, false, true, true);
            return;
        }

        _currentFetchPlaylistIdx++;
        _currentFetchPageStart = 0;

        var totalPlaylists = _syncState.selectedPlaylistIds.size();
        if (_progressBar != null && totalPlaylists > 0) {
            var curPl = _currentFetchPlaylistIdx < totalPlaylists ? (_currentFetchPlaylistIdx + 1) : totalPlaylists;
            var pct = (_currentFetchPlaylistIdx.toFloat() / totalPlaylists.toFloat()) * 100.0;
            _progressBar.setDisplayString(Lang.format(
                UiHelper.loadStr($.Rez.Strings.labelPlaylistProgress),
                [curPl.toString(), totalPlaylists.toString()]
            ));
            _progressBar.setProgress(pct);
        }

        _fetchAwaitingResponse = false;
    }

    function onTrackReAuthResult(responseCode as Number, data as Dictionary?) as Void {
        if (responseCode == 200) {
            _fetchAwaitingResponse = false;
            if (_fetchPollTimer == null) {
                startForegroundPoll();
            } else {
                onForegroundPollTick();
            }
        } else {
            stopForegroundPoll();
            _storage.clearPendingSyncTracks();
            _fetchCancelled = true;
            _progressBar = null;
            showSyncError(
                UiHelper.loadStr($.Rez.Strings.errorAuthFailed),
                responseCode,
                false,
                true,
                true
            );
        }
    }

    function onAllForegroundTracksFetched() as Void {
        _fetchCancelled = false;
        _progressBar = null;

        if (_quickSync) {
            confirmStartDownload(_pendingNewTrackCount);
            return;
        }

        var menu = new WatchUi.Menu2({
            :title => UiHelper.loadStr($.Rez.Strings.labelReadyToSync)
        });
        var summary = Lang.format(
            UiHelper.loadStr($.Rez.Strings.labelSyncSummary),
            [_syncState.selectedPlaylistIds.size().toString(), _pendingNewTrackCount.toString()]
        );
        menu.addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelStartSync),
            summary,
            :start_sync,
            new NavIconDrawable(:sync),
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.labelCancel),
            null,
            :cancel,
            null
        ));

        showSyncScreen(
            menu,
            new ReadyToSyncMenuDelegate(self, _pendingNewTrackCount),
            true
        );
    }

    function confirmStartDownload(estimatedTracks as Number) as Void {
        if (estimatedTracks == 0) {
            _syncState = _storage.loadSyncState();
            if (_storage.hasPendingSyncTracks()) {
                _storage.reconcileSyncedTracksFromPending(_syncState.selectedPlaylistIds, null);
            }
            _storage.clearPendingSyncTracks();
            _storage.clearSyncProgress();
            getApp().bumpLibraryRevision();
            if (!_showPlaybackOnFinish) {
                getApp().markReturnToPlaylists();
            }
            finishSyncView();
            UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.toastAllUpToDate));
            return;
        }

        if (!ScaleHelper.isSyncTransportConfigured()) {
            showSyncError(
                UiHelper.loadStr($.Rez.Strings.labelWifiNotConfigured),
                -1,
                false,
                _quickSync,
                true
            );
            return;
        }

        _storage.saveSyncProgressDict({"phase" => "starting"});
        _progressBar = new WatchUi.ProgressBar(
            UiHelper.loadStr($.Rez.Strings.labelConnectingWifi),
            null
        );
        showSyncScreen(
            _progressBar,
            new DownloadProgressDelegate(self),
            true
        );

        startDownloadPoll();
        Communications.startSync();
    }

    function cancelReadyToSync() as Void {
        _storage.clearPendingSyncTracks();
        _storage.clearSyncProgress();
        finishSyncView();
    }

    private function startDownloadPoll() as Void {
        stopDownloadPoll();
        _downloadPollTimer = new Timer.Timer();
        (_downloadPollTimer as Timer.Timer).start(method(:onDownloadPollTick), 500, true);
    }

    private function stopDownloadPoll() as Void {
        if (_downloadPollTimer != null) {
            (_downloadPollTimer as Timer.Timer).stop();
            _downloadPollTimer = null;
        }
    }

    function onDownloadPollTick() as Void {
        var progress = _storage.loadSyncProgressDict();
        var phase = progress != null ? progress["phase"] as String? : null;
        if (phase == null) {
            return;
        }

        if (phase.equals("starting")) {
            if (_progressBar != null) {
                _progressBar.setDisplayString(UiHelper.loadStr($.Rez.Strings.labelConnectingWifi));
                _progressBar.setProgress(null);
            }
        } else if (phase.equals("downloading")) {
            var current = progress["current"] as Number?;
            var total = progress["total"] as Number?;
            var percent = progress["percent"] as Number?;
            if (_progressBar != null) {
                if (current != null && total != null && total > 0) {
                    _progressBar.setDisplayString(Lang.format(
                        UiHelper.loadStr($.Rez.Strings.labelTrackProgress),
                        [current.toString(), total.toString()]
                    ));
                }
                if (percent != null) {
                    _progressBar.setProgress(percent.toFloat());
                }
            }
        } else if (phase.equals("complete")) {
            var syncedTotal = progress["total"] as Number?;
            var failedTotal = progress["failed"] as Number?;
            completeDownloadSuccess(syncedTotal, failedTotal);
        } else if (phase.equals("error")) {
            var errCode = progress["errorCode"] as Number?;
            completeDownloadError(errCode != null ? errCode : -1);
        } else if (phase.equals("cancelled")) {
            completeDownloadCancelled();
        }
    }

    private function completeDownloadSuccess(syncedTotal as Number?, failedTotal as Number?) as Void {
        stopDownloadPoll();
        _storage.clearPendingSyncTracks();
        _storage.clearSyncProgress();
        _progressBar = null;
        getApp().bumpLibraryRevision();
        if (!_showPlaybackOnFinish) {
            getApp().markReturnToPlaylists();
        }
        finishSyncView();
        var msg = UiHelper.loadStr($.Rez.Strings.syncComplete);
        if (syncedTotal != null && syncedTotal > 0) {
            if (failedTotal != null && failedTotal > 0) {
                msg = Lang.format(
                    UiHelper.loadStr($.Rez.Strings.labelTracksSyncedPartial),
                    [syncedTotal.toString(), failedTotal.toString()]
                );
            } else {
                msg = Lang.format(UiHelper.loadStr($.Rez.Strings.labelTracksSynced), [syncedTotal.toString()]);
            }
        }
        UiHelper.safeShowToast(msg);
    }

    private function completeDownloadError(errCode as Number) as Void {
        stopDownloadPoll();
        _storage.clearPendingSyncTracks();
        _storage.clearSyncProgress();
        _progressBar = null;
        getApp().bumpLibraryRevision();
        var msg = errCode == 401
            ? UiHelper.loadStr($.Rez.Strings.errorAuthFailed)
            : networkErrorText(errCode);
        showSyncError(msg, errCode, false, true, true);
    }

    private function completeDownloadCancelled() as Void {
        stopDownloadPoll();
        _storage.clearPendingSyncTracks();
        _storage.clearSyncProgress();
        _progressBar = null;
        getApp().bumpLibraryRevision();
        finishSyncView();
        UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.labelSyncCancelled));
    }

    function onDownloadUserSelect() as Void {
        var progress = _storage.loadSyncProgressDict();
        var phase = progress != null ? progress["phase"] as String? : null;
        if (phase != null && phase.equals("complete")) {
            completeDownloadSuccess(progress["total"] as Number?, progress["failed"] as Number?);
        } else if (phase != null && phase.equals("error")) {
            var errCode = progress["errorCode"] as Number?;
            completeDownloadError(errCode != null ? errCode : -1);
        } else if (phase != null && phase.equals("cancelled")) {
            completeDownloadCancelled();
        }
    }

    function onDownloadUserDismiss() as Void {
        var progress = _storage.loadSyncProgressDict();
        var phase = progress != null ? progress["phase"] as String? : null;
        if (phase != null && phase.equals("complete")) {
            completeDownloadSuccess(progress["total"] as Number?, progress["failed"] as Number?);
            return;
        }
        if (phase != null && phase.equals("error")) {
            var errCode = progress["errorCode"] as Number?;
            completeDownloadError(errCode != null ? errCode : -1);
            return;
        }
        if (phase != null && phase.equals("cancelled")) {
            completeDownloadCancelled();
            return;
        }
        cancelBackgroundDownload();
    }

    function cancelBackgroundDownload() as Void {
        stopDownloadPoll();
        _storage.saveCancelRequested(true);
        _storage.clearPendingSyncTracks();
        _storage.clearSyncProgress();
        _progressBar = null;
        getApp().bumpLibraryRevision();
        finishSyncView();
    }
}

class SyncCheckboxDelegate extends WatchUi.Menu2InputDelegate {
    private var _controller as SyncFlowController;
    private var _storage as StorageManager;
    private var _draftSelectedIds as Array;

    function initialize(controller as SyncFlowController, storage as StorageManager, draftSelectedIds as Array) {
        Menu2InputDelegate.initialize();
        _controller = controller;
        _storage = storage;
        _draftSelectedIds = draftSelectedIds;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var cbItem = item as WatchUi.CheckboxMenuItem;
        var pid = cbItem.getId() as String;
        if (cbItem.isChecked()) {
            if (!_storage.canSelectPlaylist(_draftSelectedIds.size())) {
                cbItem.setChecked(false);
                UiHelper.safeShowToast("Max " + _storage.getMaxPlaylists());
                return;
            }
            addDraftId(pid);
        } else {
            removeDraftId(pid);
        }
    }

    function onDone() as Void {
        if (_draftSelectedIds.size() == 0) {
            UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.errorSelectPlaylists));
            return;
        }
        var syncState = _storage.loadSyncState();
        syncState.selectedPlaylistIds = _draftSelectedIds;
        _storage.saveSyncState(syncState);
        _controller.startForegroundTrackFetch();
    }

    function onBack() as Void {
        // Discard unsaved checkbox toggles unless Done was selected
        _controller.finishSyncView();
    }

    function getDraftSelectedIds() as Array {
        return _draftSelectedIds;
    }

    private function addDraftId(id as String) as Void {
        for (var i = 0; i < _draftSelectedIds.size(); i++) {
            if ((_draftSelectedIds[i] as String).equals(id)) {
                return;
            }
        }
        _draftSelectedIds.add(id);
    }

    private function removeDraftId(id as String) as Void {
        var next = [];
        for (var i = 0; i < _draftSelectedIds.size(); i++) {
            var cur = _draftSelectedIds[i] as String;
            if (!cur.equals(id)) {
                next.add(cur);
            }
        }
        _draftSelectedIds = next;
    }
}

class SyncErrorMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _controller as SyncFlowController;

    function initialize(controller as SyncFlowController) {
        Menu2InputDelegate.initialize();
        _controller = controller;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :retry_playlists) {
            if (_controller.isQuickSync()) {
                _controller.startQuickSync(true);
            } else {
                _controller.beginPlaylistFetch(true);
            }
        } else if (id == :retry_fetch) {
            if (_controller.isQuickSync()) {
                _controller.startQuickSync(true);
            } else {
                _controller.startForegroundTrackFetch();
            }
        } else if (id == :use_cached) {
            var cached = _controller.loadPlaylistsFallback();
            if (cached.size() > 0) {
                _controller.showPlaylistCheckboxMenu(cached, true);
            }
        } else if (id == :settings) {
            SettingsWizardFlow.openChoice(true, _controller.shouldShowPlaybackOnFinish());
        } else if (id == :back) {
            _controller.finishSyncView();
        }
    }

    function onBack() as Void {
        _controller.finishSyncView();
    }
}

class ReadyToSyncMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _controller as SyncFlowController;
    private var _estimatedTracks as Number;

    function initialize(controller as SyncFlowController, estimatedTracks as Number) {
        Menu2InputDelegate.initialize();
        _controller = controller;
        _estimatedTracks = estimatedTracks;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :start_sync) {
            _controller.confirmStartDownload(_estimatedTracks);
        } else if (id == :cancel) {
            _controller.cancelReadyToSync();
        }
    }

    function onBack() as Void {
        _controller.cancelReadyToSync();
    }
}

class SyncProgressBackDelegate extends WatchUi.BehaviorDelegate {
    private var _onCancel as (Method() as Void);

    function initialize(onCancel as (Method() as Void)) {
        BehaviorDelegate.initialize();
        _onCancel = onCancel;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var key = evt.getKey();
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            return onBack();
        }
        return false;
    }

    function onBack() as Lang.Boolean {
        _onCancel.invoke();
        return true;
    }
}

class DownloadProgressDelegate extends WatchUi.BehaviorDelegate {
    private var _controller as SyncFlowController;

    function initialize(controller as SyncFlowController) {
        BehaviorDelegate.initialize();
        _controller = controller;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var key = evt.getKey();
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            return onBack();
        }
        if (key == WatchUi.KEY_ENTER) {
            return onSelect();
        }
        return false;
    }

    function onSelect() as Lang.Boolean {
        _controller.onDownloadUserSelect();
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        return onSelect();
    }

    function onBack() as Lang.Boolean {
        _controller.onDownloadUserDismiss();
        return true;
    }
}
