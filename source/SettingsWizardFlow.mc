import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.Communications;
import Toybox.Cryptography;
import Toybox.System;

class SettingsWizardFlow {
    private var _storage as StorageManager;
    private var _client as JellyfinClient;

    private var _serverUrl as String = "";
    private var _username as String = "";
    private var _password as String = "";

    private var _sessionId as String = "";
    private var _readToken as String = "";
    private var _attemptCount as Number = 0;
    private var _cancelled as Boolean = false;
    private var _qrStartTime as Number = 0;
    private var _qrLastError as String = "";
    private var _gcmMenu as GcmInfoMenu? = null;

    private var _showPlaybackOnFinish as Boolean = false;
    private var _returnToPlaybackOnCancel as Boolean = false;
    private var _enteredFromChoice as Boolean = false;
    private var _authReturnTo as Symbol = :gcm;
    private var _qrViewActive as Boolean = false;
    private var _qrFetchInFlight as Boolean = false;
    private var _qrFetchIsManual as Boolean = false;

    private static const MAX_ATTEMPTS = 10;
    private static const TIMEOUT_SECONDS = 300;

    function initialize() {
        _storage = new StorageManager();
        _client = new JellyfinClient(_storage);
    }

    static function openChoice(replaceCurrent as Boolean, showPlaybackOnFinish as Boolean) as Void {
        var flow = new SettingsWizardFlow();
        flow.setShowPlaybackOnFinish(showPlaybackOnFinish);
        flow.showChoiceMenu(replaceCurrent);
    }

    static function openGcm(replaceCurrent as Boolean, showPlaybackOnFinish as Boolean) as Void {
        var flow = new SettingsWizardFlow();
        flow.setShowPlaybackOnFinish(showPlaybackOnFinish);
        flow.showGcmMenu(replaceCurrent);
    }

    static function openChoiceFromPlayback() as Void {
        var flow = new SettingsWizardFlow();
        flow.setShowPlaybackOnFinish(true);
        flow.setReturnToPlaybackOnCancel(true);
        flow.showChoiceMenu(true);
    }

    static function openGcmFromPlayback() as Void {
        var flow = new SettingsWizardFlow();
        flow.setShowPlaybackOnFinish(true);
        flow.setReturnToPlaybackOnCancel(true);
        flow.showGcmMenu(true);
    }

    function setShowPlaybackOnFinish(val as Boolean) as Void {
        _showPlaybackOnFinish = val;
    }

    function shouldShowPlaybackOnFinish() as Boolean {
        return _showPlaybackOnFinish;
    }

    function setReturnToPlaybackOnCancel(val as Boolean) as Void {
        _returnToPlaybackOnCancel = val;
    }

    function shouldReturnToPlaybackOnCancel() as Boolean {
        return _returnToPlaybackOnCancel;
    }

    private function showWizardScreen(view as WatchUi.Views, delegate as WatchUi.InputDelegates, replaceCurrent as Boolean) as Void {
        UiHelper.showScreen(view, delegate, replaceCurrent, _showPlaybackOnFinish);
    }

    function showChoiceMenu(replaceCurrent as Boolean) as Void {
        _enteredFromChoice = false;
        var menu = new WatchUi.Menu2({:title => UiHelper.loadStr($.Rez.Strings.welcomeTitle)});
        menu.addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.wizardQrTitle),
            UiHelper.loadStr($.Rez.Strings.subQrScan),
            :qr,
            new NavIconDrawable(:qr),
            null
        ));
        menu.addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.wizardGcmTitle),
            UiHelper.loadStr($.Rez.Strings.subGcmApp),
            :gcm,
            new NavIconDrawable(:phone),
            null
        ));

        showWizardScreen(menu, new SetupChoiceMenuDelegate(self), replaceCurrent);
    }

    function openGcmFromChoice() as Void {
        _enteredFromChoice = true;
        showGcmMenu(true);
    }

    function showGcmMenu(replaceCurrent as Boolean) as Void {
        var menu = new GcmInfoMenu(self);
        _gcmMenu = menu;
        showWizardScreen(menu, new GcmInfoMenuDelegate(self), replaceCurrent);
    }

    function onBackFromGcm() as Void {
        if (_enteredFromChoice) {
            showChoiceMenu(true);
        } else {
            exitWizard();
        }
    }

    function onGcmSettingsChanged() as Void {
        if (_gcmMenu != null) {
            showGcmMenu(true);
        }
    }

    function clearGcmRef(menu as GcmInfoMenu) as Void {
        if (_gcmMenu == menu) {
            _gcmMenu = null;
        }
    }

    function showQrView(replaceCurrent as Boolean) as Void {
        _cancelled = false;
        _qrViewActive = true;
        var qrView = new QrPairingView(_sessionId, TIMEOUT_SECONDS, _qrStartTime);
        if (_qrLastError.length() > 0) {
            qrView.setError(_qrLastError);
        }
        qrView.setPollCallback(method(:pollQrResult));
        showWizardScreen(qrView, new QrPairingDelegate(self, qrView), replaceCurrent);
    }

    function onBackFromQr() as Void {
        _qrViewActive = false;
        _qrFetchInFlight = false;
        _qrFetchIsManual = false;
        _readToken = "";
        _client.cancelPendingRequests();
        showChoiceMenu(true);
    }

    function exitWizard() as Void {
        var token = _storage.getAuthToken();
        if (_returnToPlaybackOnCancel || (_showPlaybackOnFinish && token != null && token.length() > 0)) {
            OpenPlayerPlaybackMenu.switchToRoot();
        } else {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }

    function finishToPlayback() as Void {
        if (_showPlaybackOnFinish) {
            OpenPlayerPlaybackMenu.switchToRoot();
        } else {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }

    function startQrSession(replaceCurrent as Boolean) as Void {
        _attemptCount = 0;
        _readToken = "";
        _cancelled = false;
        _qrViewActive = false;
        _qrFetchInFlight = false;
        _qrFetchIsManual = false;
        _qrLastError = "";
        showWizardScreen(
            new WatchUi.ProgressBar(UiHelper.loadStr($.Rez.Strings.wizardQrLoading), null),
            new WizardProgressBackDelegate(method(:cancelCreateSession)),
            replaceCurrent
        );
        createQrSession();
    }

    function generateSessionId() as String {
        var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
        var charCount = chars.length();
        // 252 = 7 * 36: discard bytes >= 252 to avoid modulo bias.
        var limit = 252;
        var result = "";
        while (result.length() < 6) {
            var bytes = Cryptography.randomBytes(12);
            for (var i = 0; i < bytes.size() && result.length() < 6; i++) {
                var b = bytes[i];
                if (b < limit) {
                    var idx = b % charCount;
                    result = result + chars.substring(idx, idx + 1);
                }
            }
        }
        return result;
    }

    private function createQrSession() as Void {
        _sessionId = generateSessionId();
        _attemptCount = _attemptCount + 1;

        var url = "https://disposable.webgears.org/create";
        var body = {
            "sessionId" => _sessionId,
            "fields" => [
                {
                    "id" => "serverUrl",
                    "name" => "Jellyfin Server URL",
                    "type" => "text",
                    "required" => true,
                },
                {
                    "id" => "username",
                    "name" => "Jellyfin Username",
                    "type" => "text",
                    "required" => true,
                },
                {
                    "id" => "password",
                    "name" => "Jellyfin Password",
                    "type" => "password",
                    "required" => true,
                },
            ],
            "timeoutSeconds" => TIMEOUT_SECONDS,
        };

        Communications.makeWebRequest(
            url,
            body,
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => {
                    "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON,
                },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            },
            method(:onCreateSessionResponse)
        );
    }

    function onCreateSessionResponse(responseCode as Number, data as Dictionary?) as Void {
        if (_cancelled) {
            return;
        }

        if (responseCode == 200 || responseCode == 201) {
            var readTokenVal = (data != null) ? (data["readToken"] as String?) : null;
            if (readTokenVal != null && readTokenVal.length() > 0) {
                _readToken = readTokenVal;
                _qrStartTime = System.getTimer();
                _qrLastError = "";
                showQrView(true);
                return;
            }
            showQrErrorMenu("Service unavailable");
            return;
        }

        if (responseCode == 409 && _attemptCount < MAX_ATTEMPTS) {
            createQrSession();
            return;
        }

        var msg = "Service unavailable";
        if (responseCode == -200) {
            msg = "No internet";
        } else if (responseCode == -201) {
            msg = "SSL error";
        } else if (responseCode == -104) {
            msg = "Connection timeout";
        } else if (responseCode == -105) {
            msg = "Server not found";
        } else if (responseCode < 0 && responseCode != -400) {
            msg = "Network error";
        }

        showQrErrorMenu(msg);
    }

    private function showQrErrorMenu(msg as String) as Void {
        var errMenu = new WatchUi.Menu2({:title => UiHelper.loadStr($.Rez.Strings.labelError)});
        errMenu.addItem(new WatchUi.MenuItem(UiHelper.loadStr($.Rez.Strings.labelRetry), msg, :retry_qr, null));
        errMenu.addItem(new WatchUi.MenuItem(UiHelper.loadStr($.Rez.Strings.wizardGcmTitle), UiHelper.loadStr($.Rez.Strings.subGcmApp), :gcm, null));
        errMenu.addItem(new WatchUi.MenuItem(UiHelper.loadStr($.Rez.Strings.labelBack), null, :back, null));
        showWizardScreen(errMenu, new WizardErrorMenuDelegate(self), true);
    }

    private function sendQrResultRequest() as Void {
        if (_readToken.length() == 0) {
            _qrFetchInFlight = false;
            return;
        }
        var url = "https://disposable.webgears.org/result/" + _sessionId;
        Communications.makeWebRequest(
            url,
            {},
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => {
                    "X-Read-Token" => _readToken,
                },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            },
            method(:onFetchResultResponse)
        );
    }

    function pollQrResult() as Void {
        if (_cancelled || !_qrViewActive || _qrFetchInFlight || _sessionId.length() == 0 || _readToken.length() == 0) {
            return;
        }
        _qrFetchInFlight = true;
        _qrFetchIsManual = false;
        sendQrResultRequest();
    }

    function fetchQrResult(qrView as QrPairingView) as Void {
        if (qrView.isTimedOut()) {
            qrView.setError(UiHelper.loadStr($.Rez.Strings.wizardTimeout));
            WatchUi.requestUpdate();
            return;
        }

        _cancelled = false;
        _qrViewActive = false;
        _qrLastError = "";
        _qrFetchIsManual = true;
        qrView.stopTimer();

        showWizardScreen(
            new WatchUi.ProgressBar(UiHelper.loadStr($.Rez.Strings.labelFetching), null),
            new WizardProgressBackDelegate(method(:cancelQrFetch)),
            true
        );

        if (!_qrFetchInFlight) {
            _qrFetchInFlight = true;
            sendQrResultRequest();
        }
    }

    function onFetchResultResponse(responseCode as Number, data as Dictionary?) as Void {
        _qrFetchInFlight = false;
        var wasManual = _qrFetchIsManual;
        _qrFetchIsManual = false;

        if (_cancelled) {
            return;
        }
        if (!wasManual && !_qrViewActive) {
            return;
        }

        if (responseCode == 200 && data != null) {
            var values = data["values"] as Dictionary?;
            if (values != null) {
                var serverUrlVal = values["serverUrl"] as String?;
                var usernameVal = values["username"] as String?;
                var passwordVal = values["password"] as String?;
                if (serverUrlVal != null && usernameVal != null && passwordVal != null &&
                    serverUrlVal.length() > 0 && usernameVal.length() > 0) {
                    _qrViewActive = false;
                    _readToken = "";
                    _serverUrl = serverUrlVal;
                    _username = usernameVal;
                    _password = passwordVal;
                    showReviewMenu();
                    return;
                }
            }
            if (wasManual) {
                failQrFetch("Invalid data received");
            }
            return;
        }

        if (responseCode == 404 || responseCode == 410) {
            _qrViewActive = false;
            _readToken = "";
            showQrErrorMenu("Session expired");
            return;
        }

        if (!wasManual) {
            return;
        }

        if (responseCode == -104) {
            failQrFetch("Connection timeout");
        } else if (responseCode == -105) {
            failQrFetch("Server not found");
        } else if (responseCode < 0) {
            failQrFetch("Network error");
        } else {
            failQrFetch("Cannot fetch data");
        }
    }

    private function failQrFetch(errText as String) as Void {
        _qrLastError = errText;
        showQrView(true);
    }

    function showReviewMenu() as Void {
        var menu = new WatchUi.Menu2({:title => UiHelper.loadStr($.Rez.Strings.reviewTitle)});
        menu.addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelSaveConnect),
            _serverUrl,
            :save,
            new NavIconDrawable(:sync),
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.usernameTitle),
            _username,
            :user,
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.passwordTitle),
            _password.length() > 0 ? "********" : "---",
            :pass,
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            UiHelper.loadStr($.Rez.Strings.labelCancel),
            null,
            :cancel,
            null
        ));

        showWizardScreen(menu, new ReviewMenuDelegate(self), true);
    }

    function connectFromGcm() as Void {
        var username = _storage.getUsername();
        var password = _storage.getPassword();
        if (username.length() > 0 && password.length() > 0) {
            _serverUrl = _storage.getServer();
            _username = username;
            _password = password;
            _authReturnTo = :gcm;
            authenticateAndSave(true);
        } else {
            UiHelper.safeShowToast("Set GCM settings first");
        }
    }

    function saveFromReview() as Void {
        _authReturnTo = :review;
        authenticateAndSave(true);
    }

    function authenticateAndSave(replaceCurrent as Boolean) as Void {
        _cancelled = false;
        showWizardScreen(
            new WatchUi.ProgressBar(UiHelper.loadStr($.Rez.Strings.loadingMessage), null),
            new WizardProgressBackDelegate(method(:cancelAuth)),
            replaceCurrent
        );
        // Save server URL only; QR username/password stay in RAM for one-time token exchange
        _storage.setServer(_serverUrl);
        _client.authenticate(_username, _password, method(:onAuthResult));
    }

    function onAuthResult(responseCode as Number, data as Dictionary?) as Void {
        if (_cancelled) {
            return;
        }

        if (responseCode == 200) {
            getApp().bumpLibraryRevision();
            _client.getPlaylists(method(:onPlaylistsForWizard));

            var doneMenu = new WatchUi.Menu2({
                :title => UiHelper.loadStr($.Rez.Strings.labelConnected)
            });
            doneMenu.addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelSyncNow),
                UiHelper.loadStr($.Rez.Strings.syncMessage),
                :sync_now,
                new NavIconDrawable(:sync),
                null
            ));
            doneMenu.addItem(new WatchUi.MenuItem(
                UiHelper.loadStr($.Rez.Strings.labelLater),
                null,
                :later,
                null
            ));
            showWizardScreen(doneMenu, new WizardDoneMenuDelegate(self), true);
            return;
        }

        var msg = "Cannot connect to server";
        if (responseCode == 401) {
            msg = UiHelper.loadStr($.Rez.Strings.errorAuthFailed);
        } else if (responseCode == -200) {
            msg = "No internet connection";
        } else if (responseCode == -201) {
            msg = "SSL error - check URL";
        } else if (responseCode == -104) {
            msg = "Connection timeout";
        }

        UiHelper.safeShowToast(msg);
        returnAfterAuthCancelOrError();
    }

    private function returnAfterAuthCancelOrError() as Void {
        if (_authReturnTo == :review) {
            showReviewMenu();
        } else {
            showGcmMenu(true);
        }
    }

    function onPlaylistsForWizard(responseCode as Number, data as Dictionary?) as Void {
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
            }
        } else {
            _storage.savePendingPlaylistResponseCode(responseCode);
        }
    }

    function cancelCreateSession() as Void {
        _cancelled = true;
        _readToken = "";
        _client.cancelPendingRequests();
        showChoiceMenu(true);
    }

    function cancelQrFetch() as Void {
        _cancelled = true;
        _qrFetchInFlight = false;
        _qrFetchIsManual = false;
        _client.cancelPendingRequests();
        showQrView(true);
    }

    function cancelAuth() as Void {
        _cancelled = true;
        _client.cancelPendingRequests();
        returnAfterAuthCancelOrError();
    }
}

class SetupChoiceMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2InputDelegate.initialize();
        _flow = flow;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :qr) {
            _flow.startQrSession(true);
        } else if (id == :gcm) {
            _flow.openGcmFromChoice();
        }
    }

    function onBack() as Void {
        _flow.exitWizard();
    }
}

class GcmInfoMenu extends WatchUi.Menu2 {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2.initialize({:title => UiHelper.loadStr($.Rez.Strings.wizardGcmTitle)});
        _flow = flow;

        var storage = new StorageManager();
        var server = storage.getServer();
        var username = storage.getUsername();
        var password = storage.getPassword();

        if (username.length() > 0 && password.length() > 0) {
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelConnect),
                server.length() > 0 ? server : "Jellyfin",
                :connect,
                new NavIconDrawable(:sync),
                null
            ));
            addItem(new WatchUi.MenuItem(
                UiHelper.loadStr($.Rez.Strings.usernameTitle),
                username,
                :user,
                null
            ));
        } else {
            addItem(new WatchUi.IconMenuItem(
                UiHelper.loadStr($.Rez.Strings.labelCheckSettings),
                UiHelper.loadStr($.Rez.Strings.wizardGcmConfigure),
                :check,
                new NavIconDrawable(:settings),
                null
            ));
        }

        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.wizardQrTitle),
            UiHelper.loadStr($.Rez.Strings.subQrScan),
            :qr,
            new NavIconDrawable(:qr),
            null
        ));
    }

    function onShow() as Void {
        getApp().setSettingsListener(new Lang.Method(_flow, :onGcmSettingsChanged));
    }

    function onHide() as Void {
        getApp().clearSettingsListener();
        _flow.clearGcmRef(self);
    }
}

class GcmInfoMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2InputDelegate.initialize();
        _flow = flow;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :connect) {
            _flow.connectFromGcm();
        } else if (id == :check) {
            var storage = new StorageManager();
            if (storage.getUsername().length() > 0 && storage.getPassword().length() > 0) {
                _flow.showGcmMenu(true);
            } else {
                UiHelper.safeShowToast(UiHelper.loadStr($.Rez.Strings.wizardGcmConfigure));
            }
        } else if (id == :qr) {
            _flow.startQrSession(true);
        }
    }

    function onBack() as Void {
        _flow.onBackFromGcm();
    }
}

class ReviewMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2InputDelegate.initialize();
        _flow = flow;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :save) {
            _flow.saveFromReview();
        } else if (id == :cancel) {
            _flow.showQrView(true);
        }
    }

    function onBack() as Void {
        _flow.showQrView(true);
    }
}

class WizardDoneMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2InputDelegate.initialize();
        _flow = flow;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :sync_now) {
            SyncFlowController.openSync(true, true, _flow.shouldShowPlaybackOnFinish());
        } else if (id == :later) {
            _flow.finishToPlayback();
        }
    }

    function onBack() as Void {
        _flow.finishToPlayback();
    }
}

class WizardErrorMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _flow as SettingsWizardFlow;

    function initialize(flow as SettingsWizardFlow) {
        Menu2InputDelegate.initialize();
        _flow = flow;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :retry_qr) {
            _flow.startQrSession(true);
        } else if (id == :gcm) {
            _flow.openGcmFromChoice();
        } else if (id == :back) {
            _flow.showChoiceMenu(true);
        }
    }

    function onBack() as Void {
        _flow.showChoiceMenu(true);
    }
}

class WizardProgressBackDelegate extends WatchUi.BehaviorDelegate {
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
