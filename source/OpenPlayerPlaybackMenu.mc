import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.Media;
import Toybox.Timer;

module OpenPlayerPlaybackMenu {
    function pushRoot() as Void {
        var menu = new PlaybackPlaylistsMenu();
        WatchUi.pushView(menu, new PlaybackPlaylistsDelegate(menu), WatchUi.SLIDE_IMMEDIATE);
    }

    function switchToRoot() as Void {
        if (getApp().isRootActive()) {
            pushRoot();
            return;
        }
        getApp().requestRootReload();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

class PlaybackPlaylistsMenu extends WatchUi.Menu2 {
    private var _builtRevision as Number = -1;
    private var _playlists as Array = [];
    private var _refreshTimer as Timer.Timer? = null;

    function initialize() {
        Menu2.initialize({:title => UiHelper.loadStr($.Rez.Strings.labelPlaylists)});
        buildItems();
    }

    private function buildItems() as Void {
        var storage = new StorageManager();
        _builtRevision = getApp().getLibraryRevision();
        var token = storage.getAuthToken();

        if (token == null || token.length() == 0) {
            _playlists = [];
            var server = storage.getServer();
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelConnectServer),
                server.length() > 0 ? server : UiHelper.loadStr($.Rez.Strings.subGcmApp),
                :connect,
                new NavIconDrawable(:settings),
                null
            ));
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelAbout),
                "v" + AboutView.APP_VERSION,
                :about,
                new NavIconDrawable(:about),
                null
            ));
            return;
        }

        _playlists = PlaybackLibrary.loadPlaylistsSummaryAndHeal(storage);

        if (_playlists.size() == 0) {
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelSyncPlaylists),
                UiHelper.loadStr($.Rez.Strings.noTracksSynced),
                :sync,
                new NavIconDrawable(:sync),
                null
            ));
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelOptions),
                UiHelper.loadStr($.Rez.Strings.subOptions),
                :options,
                new NavIconDrawable(:options),
                null
            ));
            return;
        }

        var tracksFmt = UiHelper.loadStr($.Rez.Strings.tracksCount);
        for (var i = 0; i < _playlists.size(); i++) {
            var pl = _playlists[i] as Dictionary;
            var name = pl["name"] as String;
            var cnt = pl["trackCount"] as Number;
            addItem(new WatchUi.MenuItem(
                name,
                Lang.format(tracksFmt, [cnt.toString()]),
                "pl_" + i,
                null
            ));
        }

        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelOptions),
            UiHelper.loadStr($.Rez.Strings.subOptions),
            :options,
            new NavIconDrawable(:options),
            null
        ));

        var sel = storage.getPlaybackPlaylistSelection();
        if (sel >= _playlists.size()) {
            sel = _playlists.size() - 1;
        }
        if (sel < 0) {
            sel = 0;
        }
        setFocus(sel);
    }

    function getPlaylists() as Array {
        return _playlists;
    }

    private function stopRefreshTimer() as Void {
        if (_refreshTimer != null) {
            (_refreshTimer as Timer.Timer).stop();
            _refreshTimer = null;
        }
    }

    function onShow() as Void {
        stopRefreshTimer();
        getApp().clearReturnToPlaylists();
        if (_builtRevision != getApp().getLibraryRevision()) {
            _refreshTimer = new Timer.Timer();
            (_refreshTimer as Timer.Timer).start(method(:onDeferredReload), 50, false);
        }
    }

    function onHide() as Void {
        stopRefreshTimer();
    }

    function onDeferredReload() as Void {
        _refreshTimer = null;
        OpenPlayerPlaybackMenu.switchToRoot();
    }
}

class PlaybackPlaylistsDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as PlaybackPlaylistsMenu;

    function initialize(menu as PlaybackPlaylistsMenu) {
        Menu2InputDelegate.initialize();
        _menu = menu;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var storage = new StorageManager();
        if (id instanceof Symbol) {
            if (id == :connect) {
                if (storage.isConfigured()) {
                    SettingsWizardFlow.openGcmFromPlayback();
                } else {
                    SettingsWizardFlow.openChoiceFromPlayback();
                }
            } else if (id == :sync) {
                SyncFlowController.openSync(false, true, true);
            } else if (id == :options) {
                OpenPlayerOptionsFlow.pushOptions();
            } else if (id == :about) {
                AboutView.pushAboutMenu();
            }
            return;
        }

        if (id instanceof String) {
            var idStr = id as String;
            if (idStr.length() > 3 && idStr.substring(0, 3).equals("pl_")) {
                var idx = idStr.substring(3, idStr.length()).toNumber();
                var playlists = _menu.getPlaylists();
                if (idx != null && idx >= 0 && idx < playlists.size()) {
                    storage.savePlaybackPlaylistSelection(idx);
                    var pl = playlists[idx] as Dictionary;
                    var pid = pl["id"] as String;
                    var pname = pl["name"] as String;
                    storage.saveActivePlaylistId(pid);
                    var savedTrackSel = storage.getPlaybackTrackSelection();
                    var pageStart = (savedTrackSel / PlaylistTracksMenu.PAGE_SIZE) * PlaylistTracksMenu.PAGE_SIZE;
                    var tracksMenu = new PlaylistTracksMenu(pid, pname, pageStart);
                    WatchUi.pushView(
                        tracksMenu,
                        new PlaylistTracksDelegate(tracksMenu, pid, pname, pageStart),
                        WatchUi.SLIDE_IMMEDIATE
                    );
                }
            }
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

class PlaylistTracksMenu extends WatchUi.Menu2 {
    static const PAGE_SIZE = 40;

    private var _playlistId as String;
    private var _playlistName as String;
    private var _pageStart as Number;
    private var _builtRevision as Number = -1;
    private var _pendingPop as Boolean = false;
    private var _filteredCount as Number = 0;
    private var _transitionTimer as Timer.Timer? = null;

    function initialize(playlistId as String, playlistName as String, pageStart as Number) {
        Menu2.initialize({:title => playlistName});
        _playlistId = playlistId;
        _playlistName = playlistName;
        _pageStart = pageStart;
        buildItems();
    }

    private function buildItems() as Void {
        var storage = new StorageManager();
        _builtRevision = getApp().getLibraryRevision();
        var pageData = storage.loadSyncedTrackPageForPlaylist(_playlistId, _pageStart, PAGE_SIZE);
        var pageTracks = pageData["tracks"] as Array;
        _filteredCount = pageData["total"] as Number;
        _pageStart = pageData["pageStart"] as Number;

        var rowOffset = 0;
        if (_pageStart > 0) {
            addItem(new WatchUi.MenuItem(
                UiHelper.loadStr($.Rez.Strings.labelPrevTracks),
                null,
                :prev_page,
                null
            ));
            rowOffset = 1;
        }

        var pageEnd = _pageStart + pageTracks.size();

        for (var i = 0; i < pageTracks.size(); i++) {
            var track = pageTracks[i] as JellyfinTrack;
            var dur = PlaybackLibrary.formatDuration(track.durationSeconds);
            var artist = track.artistName;
            var hasArtist = artist != null && artist.length() > 0 && !artist.equals("Unknown Artist");
            var sub = null as String?;
            if (dur.length() > 0 && hasArtist) {
                sub = dur + " · " + artist;
            } else if (dur.length() > 0) {
                sub = dur;
            } else if (hasArtist) {
                sub = artist;
            }
            addItem(new WatchUi.MenuItem(
                track.name,
                sub,
                "trk_" + (_pageStart + i),
                null
            ));
        }

        if (pageEnd < _filteredCount) {
            addItem(new WatchUi.MenuItem(
                UiHelper.loadStr($.Rez.Strings.labelMoreTracks),
                (pageEnd + 1) + "-" + _filteredCount,
                :next_page,
                null
            ));
        }

        if (_filteredCount > 0) {
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelRemoveTrack),
                null,
                :remove_track,
                new NavIconDrawable(:trash),
                null
            ));
        }

        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelRemovePlaylist),
            null,
            :remove_playlist,
            new NavIconDrawable(:clear),
            null
        ));

        var sel = storage.getPlaybackTrackSelection();
        if (sel >= _pageStart && sel < pageEnd) {
            setFocus(rowOffset + (sel - _pageStart));
        }
    }

    function markPendingPop() as Void {
        _pendingPop = true;
    }

    private function stopTransitionTimer() as Void {
        if (_transitionTimer != null) {
            (_transitionTimer as Timer.Timer).stop();
            _transitionTimer = null;
        }
    }

    function onShow() as Void {
        stopTransitionTimer();
        if (_pendingPop) {
            _pendingPop = false;
            _transitionTimer = new Timer.Timer();
            (_transitionTimer as Timer.Timer).start(method(:onDeferredPop), 50, false);
            return;
        }
        if (_builtRevision != getApp().getLibraryRevision()) {
            _transitionTimer = new Timer.Timer();
            (_transitionTimer as Timer.Timer).start(method(:onDeferredRefresh), 50, false);
        }
    }

    function onHide() as Void {
        stopTransitionTimer();
    }

    function onDeferredPop() as Void {
        _transitionTimer = null;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    function onDeferredRefresh() as Void {
        _transitionTimer = null;
        var storage = new StorageManager();
        if (storage.getSyncedTrackCountForPlaylist(_playlistId) == 0) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            return;
        }
        var refreshed = new PlaylistTracksMenu(_playlistId, _playlistName, _pageStart);
        UiHelper.replaceTopMenu(
            refreshed,
            new PlaylistTracksDelegate(refreshed, _playlistId, _playlistName, _pageStart)
        );
    }
}

class PlaylistTracksDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as PlaylistTracksMenu;
    private var _playlistId as String;
    private var _playlistName as String;
    private var _pageStart as Number;

    function initialize(menu as PlaylistTracksMenu, playlistId as String, playlistName as String, pageStart as Number) {
        Menu2InputDelegate.initialize();
        _menu = menu;
        _playlistId = playlistId;
        _playlistName = playlistName;
        _pageStart = pageStart;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id instanceof Symbol) {
            if (id == :prev_page) {
                var prevStart = _pageStart - PlaylistTracksMenu.PAGE_SIZE;
                if (prevStart < 0) { prevStart = 0; }
                var prevMenu = new PlaylistTracksMenu(_playlistId, _playlistName, prevStart);
                UiHelper.replaceTopMenu(
                    prevMenu,
                    new PlaylistTracksDelegate(prevMenu, _playlistId, _playlistName, prevStart)
                );
            } else if (id == :next_page) {
                var nextStart = _pageStart + PlaylistTracksMenu.PAGE_SIZE;
                var nextMenu = new PlaylistTracksMenu(_playlistId, _playlistName, nextStart);
                UiHelper.replaceTopMenu(
                    nextMenu,
                    new PlaylistTracksDelegate(nextMenu, _playlistId, _playlistName, nextStart)
                );
            } else if (id == :remove_track) {
                var rmMenu = new RemoveTrackMenu(_playlistId, _pageStart);
                WatchUi.pushView(
                    rmMenu,
                    new RemoveTrackDelegate(rmMenu, _playlistId),
                    WatchUi.SLIDE_IMMEDIATE
                );
            } else if (id == :remove_playlist) {
                UiHelper.pushConfirm(
                    UiHelper.loadStr($.Rez.Strings.promptRemovePlaylist),
                    _playlistName,
                    method(:onConfirmRemovePlaylist)
                );
            }
            return;
        }

        if (id instanceof String) {
            var idStr = id as String;
            if (idStr.length() > 4 && idStr.substring(0, 4).equals("trk_")) {
                var absIdx = idStr.substring(4, idStr.length()).toNumber();
                if (absIdx != null) {
                    var storage = new StorageManager();
                    storage.saveActivePlaylistId(_playlistId);
                    storage.savePlaybackPosition(absIdx);
                    storage.savePlaybackTrackSelection(absIdx);
                    Media.startPlayback(null);
                }
            }
        }
    }

    function onConfirmRemovePlaylist() as Void {
        var storage = new StorageManager();
        PlaybackLibrary.removePlaylist(storage, _playlistId);
        UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.toastPlaylistRemoved));
        _menu.markPendingPop();
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

class RemoveTrackMenu extends WatchUi.Menu2 {
    private var _pendingPop as Boolean = false;
    private var _popTimer as Timer.Timer? = null;

    function initialize(playlistId as String, pageStart as Number) {
        Menu2.initialize({:title => UiHelper.loadStr($.Rez.Strings.labelRemoveTrack)});
        var storage = new StorageManager();
        var pageData = storage.loadSyncedTrackPageForPlaylist(playlistId, pageStart, PlaylistTracksMenu.PAGE_SIZE);
        var pageTracks = pageData["tracks"] as Array;
        var resolvedStart = pageData["pageStart"] as Number;
        for (var i = 0; i < pageTracks.size(); i++) {
            var track = pageTracks[i] as JellyfinTrack;
            addItem(new WatchUi.MenuItem(track.name, null, "rm_" + (resolvedStart + i), null));
        }
    }

    function markPendingPop() as Void {
        _pendingPop = true;
    }

    private function stopPopTimer() as Void {
        if (_popTimer != null) {
            (_popTimer as Timer.Timer).stop();
            _popTimer = null;
        }
    }

    function onShow() as Void {
        stopPopTimer();
        if (_pendingPop) {
            _pendingPop = false;
            _popTimer = new Timer.Timer();
            (_popTimer as Timer.Timer).start(method(:onDeferredPop), 50, false);
        }
    }

    function onHide() as Void {
        stopPopTimer();
    }

    function onDeferredPop() as Void {
        _popTimer = null;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

class RemoveTrackDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as RemoveTrackMenu;
    private var _playlistId as String;
    private var _targetTrackIdx as Number = -1;

    function initialize(menu as RemoveTrackMenu, playlistId as String) {
        Menu2InputDelegate.initialize();
        _menu = menu;
        _playlistId = playlistId;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id instanceof String) {
            var idStr = id as String;
            if (idStr.length() > 3 && idStr.substring(0, 3).equals("rm_")) {
                var absIdx = idStr.substring(3, idStr.length()).toNumber();
                if (absIdx != null) {
                    _targetTrackIdx = absIdx;
                    UiHelper.pushConfirm(
                        UiHelper.loadStr($.Rez.Strings.promptRemoveTrack),
                        item.getLabel(),
                        method(:onConfirmRemoveTrack)
                    );
                }
            }
        }
    }

    function onConfirmRemoveTrack() as Void {
        if (_targetTrackIdx >= 0) {
            var storage = new StorageManager();
            PlaybackLibrary.removeTrackAt(storage, _playlistId, _targetTrackIdx);
            UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.toastTrackRemoved));
            _menu.markPendingPop();
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}
