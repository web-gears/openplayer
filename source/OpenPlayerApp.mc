import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.Media;
import Toybox.Communications;

(:background)
class OpenPlayerApp extends Application.AudioContentProviderApp {
    private var _storage as StorageManager;
    private var _shuffle as Boolean = false;
    private var _repeatMode as Media.RepeatMode? = null;
    private var _mode as String = "music";
    private var _libraryRevision as Number = 0;
    private var _settingsListener as (Method() as Void)?;
    private var _returnToPlaylistsPending as Boolean = false;

    function initialize() {
        AudioContentProviderApp.initialize();
        _storage = new StorageManager();
        _mode = _storage.getPlaybackMode();
        _shuffle = _storage.getShuffle();
        var rep = _storage.getRepeatMode();
        if (rep != null) {
            _repeatMode = rep as Media.RepeatMode;
        }
    }

    function isPodcastMode() as Boolean {
        return _mode.equals("podcast");
    }

    function setMode(mode as String) as Void {
        if (mode.equals("podcast")) {
            _mode = "podcast";
        } else {
            _mode = "music";
        }
        _storage.savePlaybackMode(_mode);
    }

    function bumpLibraryRevision() as Void {
        _libraryRevision++;
    }

    function getLibraryRevision() as Number {
        return _libraryRevision;
    }

    function markReturnToPlaylists() as Void {
        _returnToPlaylistsPending = true;
    }

    function clearReturnToPlaylists() as Void {
        _returnToPlaylistsPending = false;
    }

    function consumeReturnToPlaylists() as Boolean {
        var val = _returnToPlaylistsPending;
        _returnToPlaylistsPending = false;
        return val;
    }

    function setSettingsListener(cb as (Method() as Void)?) as Void {
        _settingsListener = cb;
    }

    function clearSettingsListener() as Void {
        _settingsListener = null;
    }

    function setShuffle(on as Boolean) as Void {
        _shuffle = on;
        _storage.saveShuffle(on);
    }

    function getShuffle() as Boolean {
        return _shuffle;
    }

    function cycleRepeatMode() as Media.RepeatMode {
        if (_repeatMode == null || _repeatMode == Media.REPEAT_MODE_OFF) {
            _repeatMode = Media.REPEAT_MODE_ONE;
        } else if (_repeatMode == Media.REPEAT_MODE_ONE) {
            _repeatMode = Media.REPEAT_MODE_ALL;
        } else {
            _repeatMode = Media.REPEAT_MODE_OFF;
        }
        _storage.saveRepeatMode(_repeatMode as Number);
        return _repeatMode;
    }

    function getRepeatMode() as Media.RepeatMode {
        return _repeatMode != null ? _repeatMode : Media.REPEAT_MODE_OFF;
    }

    function onStart(state as Dictionary?) as Void {}

    function onStop(state as Dictionary?) as Void {}

    function onSettingsChanged() as Void {
        if (_settingsListener != null) {
            _settingsListener.invoke();
        }
        WatchUi.requestUpdate();
    }

    function getContentDelegate(playref) as Media.ContentDelegate {
        return new OpenPlayerContentDelegate();
    }

    function getSyncDelegate() as Communications.SyncDelegate? {
        return new OpenPlayerSyncDelegate();
    }

    function getPlaybackConfigurationView() as [WatchUi.Views] or
        [WatchUi.Views, WatchUi.InputDelegates] {
        return [
            new RootLauncherView(:playback),
            new RootLauncherDelegate(),
        ];
    }

    function getInitialView() as [WatchUi.Views] or
        [WatchUi.Views, WatchUi.InputDelegates] {
        return [
            new RootLauncherView(:initial),
            new RootLauncherDelegate(),
        ];
    }

    function getSyncConfigurationView() as [WatchUi.Views] or
        [WatchUi.Views, WatchUi.InputDelegates] {
        return [
            new RootLauncherView(:sync),
            new RootLauncherDelegate(),
        ];
    }
}

function getApp() as OpenPlayerApp {
    return Application.getApp() as OpenPlayerApp;
}
