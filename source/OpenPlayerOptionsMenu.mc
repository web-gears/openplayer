import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.Timer;

module OpenPlayerOptionsFlow {
    function pushOptions() as Void {
        var menu = new OptionsMenu();
        WatchUi.pushView(menu, new OptionsMenuDelegate(menu), WatchUi.SLIDE_IMMEDIATE);
    }
}

class OptionsMenu extends WatchUi.Menu2 {
    private var _pendingPop as Boolean = false;
    private var _builtRevision as Number = -1;
    private var _builtQuickSyncCount as Number = 0;
    private var _transitionTimer as Timer.Timer? = null;

    function initialize() {
        Menu2.initialize({:title => UiHelper.loadStr($.Rez.Strings.labelOptions)});
        _builtRevision = getApp().getLibraryRevision();
        getApp().clearReturnToPlaylists();
        var storage = new StorageManager();
        var selectedCount = storage.loadSyncState().selectedPlaylistIds.size();
        _builtQuickSyncCount = selectedCount;

        if (storage.isConfigured()) {
            if (selectedCount > 0) {
                addItem(new WatchUi.IconMenuItem(
                    UiHelper.loadStr($.Rez.Strings.labelQuickSync),
                    Lang.format(UiHelper.loadStr($.Rez.Strings.subQuickSync), [selectedCount.toString()]),
                    :quick_sync,
                    new NavIconDrawable(:sync),
                    null
                ));
            }
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelSyncPlaylists),
                UiHelper.loadStr($.Rez.Strings.subSyncAction),
                :sync,
                new NavIconDrawable(:sync),
                null
            ));
        }

        addItem(new WatchUi.ToggleMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelSwitchPodcast),
            {
                :enabled => UiHelper.loadStr($.Rez.Strings.subPodcastModeOn),
                :disabled => UiHelper.loadStr($.Rez.Strings.subPodcastModeOff)
            },
            :mode_podcast,
            getApp().isPodcastMode(),
            null
        ));

        var server = storage.getServer();
        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelSettings),
            server.length() > 0 ? server : UiHelper.loadStr($.Rez.Strings.subGcmApp),
            :settings,
            new NavIconDrawable(:settings),
            null
        ));

        var syncedCount = storage.getSyncedTrackCount();
        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelClearDownloads),
            Lang.format(UiHelper.loadStr($.Rez.Strings.tracksCount), [syncedCount.toString()]),
            :clear,
            new NavIconDrawable(:clear),
            null
        ));

        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelAbout),
            "v" + AboutView.APP_VERSION,
            :about,
            new NavIconDrawable(:about),
            null
        ));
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
        if (_pendingPop || getApp().consumeReturnToPlaylists()) {
            _pendingPop = false;
            _transitionTimer = new Timer.Timer();
            (_transitionTimer as Timer.Timer).start(method(:onDeferredPop), 50, false);
            return;
        }
        var currentSelectedCount = (new StorageManager()).loadSyncState().selectedPlaylistIds.size();
        if (_builtRevision != getApp().getLibraryRevision() || _builtQuickSyncCount != currentSelectedCount) {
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
        var refreshed = new OptionsMenu();
        UiHelper.replaceTopMenu(refreshed, new OptionsMenuDelegate(refreshed));
    }
}

class OptionsMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as OptionsMenu;

    function initialize(menu as OptionsMenu) {
        Menu2InputDelegate.initialize();
        _menu = menu;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :quick_sync) {
            SyncFlowController.openQuickSync(false, false);
        } else if (id == :sync) {
            SyncFlowController.openSync(false, false, false);
        } else if (id == :mode_podcast) {
            var isPod = (item as WatchUi.ToggleMenuItem).isEnabled();
            getApp().setMode(isPod ? "podcast" : "music");
            UiHelper.safeShowToast(
                isPod
                    ? UiHelper.loadStr($.Rez.Strings.toastPodcastMode)
                    : UiHelper.loadStr($.Rez.Strings.toastMusicMode)
            );
        } else if (id == :settings) {
            SettingsWizardFlow.openChoice(false, false);
        } else if (id == :clear) {
            UiHelper.pushConfirm(
                UiHelper.loadStr($.Rez.Strings.promptClearDownloads),
                item.getSubLabel(),
                method(:onConfirmClear)
            );
        } else if (id == :about) {
            AboutView.pushAboutMenu();
        }
    }

    function onConfirmClear() as Void {
        PlaybackLibrary.clearDownloads(new StorageManager());
        UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.toastDownloadsCleared));
        _menu.markPendingPop();
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}
