import Toybox.Test;
import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.Application;
import Toybox.Media;

(:test)
class MockConfirmActionCallback {
    public var invoked as Boolean = false;

    function onConfirm() as Void {
        invoked = true;
    }
}

(:test)
class MockQrPollCallback {
    public var count as Number = 0;

    function onPoll() as Void {
        count = count + 1;
    }
}

(:test)
class DelegateFlowTests {

    // Tier 2: Test OpenPlayerConfirmDelegate invokes callback only on :confirm MenuItem and title formatting
    (:test)
    static function testNativeConfirmDelegate(logger as Test.Logger) as Boolean {
        Test.assertEqualMessage(
            UiHelper.formatConfirmTitle("Remove Playlist?", "Workout"),
            "Remove Playlist (Workout)?",
            "Detail should be inserted in parentheses before '?'"
        );
        Test.assertEqualMessage(
            UiHelper.formatConfirmTitle("Remove Playlist?", null),
            "Remove Playlist?",
            "Null detail should keep original prompt"
        );
        Test.assertEqualMessage(
            UiHelper.formatConfirmTitle("Remove Playlist?", ""),
            "Remove Playlist?",
            "Empty detail should keep original prompt"
        );

        var mockCb = new MockConfirmActionCallback();
        var delegate = new OpenPlayerConfirmDelegate(mockCb.method(:onConfirm));

        delegate.onSelect(new WatchUi.MenuItem("No", null, :cancel, null));
        Test.assertEqualMessage(mockCb.invoked, false, ":cancel MenuItem should not invoke confirm callback");

        delegate.onBack();
        Test.assertEqualMessage(mockCb.invoked, false, "onBack should not invoke confirm callback");

        delegate.onSelect(new WatchUi.MenuItem("Yes", null, :confirm, null));
        Test.assertEqualMessage(mockCb.invoked, true, ":confirm MenuItem should invoke confirm callback");

        return true;
    }

    // Tier 2: Test SyncCheckboxDelegate keeps toggles in draft and discards on Back
    (:test)
    static function testSyncCheckboxDraftAndBackDiscard(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var initial = new SyncState();
        initial.addPlaylist("pl_1");
        storage.saveSyncState(initial);

        var ctrl = new SyncFlowController();
        var item1 = new WatchUi.CheckboxMenuItem("Playlist 1", "1 synced", "pl_1", true, null);
        var item2 = new WatchUi.CheckboxMenuItem("Playlist 2", "Not synced", "pl_2", false, null);

        var delegate = new SyncCheckboxDelegate(ctrl, storage, ["pl_1"]);

        // Simulate user toggling Playlist 2 ON in CheckboxMenu
        item2.setChecked(true);
        delegate.onSelect(item2);
        Test.assertEqualMessage(delegate.getDraftSelectedIds().size(), 2, "Draft should contain 2 selected playlists");

        // Storage must remain untouched until Done is confirmed
        var storedBeforeBack = storage.loadSyncState();
        Test.assertEqualMessage(storedBeforeBack.selectedPlaylistIds.size(), 1, "Toggling should not persist before Done");

        // Simulate user pressing Back -> draft discarded
        delegate.onBack();
        var storedAfterBack = storage.loadSyncState();
        Test.assertEqualMessage(storedAfterBack.selectedPlaylistIds.size(), 1, "onBack should discard unsaved toggles");
        Test.assertEqualMessage(storedAfterBack.isPlaylistSelected("pl_1"), true, "Original selection pl_1 must remain");
        Test.assertEqualMessage(storedAfterBack.isPlaylistSelected("pl_2"), false, "Unsaved pl_2 must not be saved on Back");

        // Simulate unchecking pl_1 cleanly in draft
        item1.setChecked(false);
        delegate.onSelect(item1);
        Test.assertEqualMessage(delegate.getDraftSelectedIds().size(), 1, "Unchecking pl_1 leaves only pl_2 in draft");

        return true;
    }

    // Tier 2: Test OptionsMenuDelegate toggles Music / Podcast mode via ToggleMenuItem
    (:test)
    static function testOptionsMenuPodcastModeToggle(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        getApp().setMode("music");
        Test.assertEqualMessage(getApp().isPodcastMode(), false, "App should start in music mode");

        var menu = new OptionsMenu();
        var delegate = new OptionsMenuDelegate(menu);
        var toggleItem = new WatchUi.ToggleMenuItem("Podcast Mode", null, :mode_podcast, true, null);

        delegate.onSelect(toggleItem);
        Test.assertEqualMessage(getApp().isPodcastMode(), true, "Selecting enabled ToggleMenuItem switches to podcast mode");
        Test.assertEqualMessage(storage.getPlaybackMode(), "podcast", "Podcast mode should persist to storage");

        toggleItem.setEnabled(false);
        delegate.onSelect(toggleItem);
        Test.assertEqualMessage(getApp().isPodcastMode(), false, "Disabling ToggleMenuItem switches back to music mode");
        Test.assertEqualMessage(storage.getPlaybackMode(), "music", "Music mode should persist to storage");

        return true;
    }

    // Tier 2: Test SyncState and playlist selection toggling
    (:test)
    static function testSyncStateSelectionToggle(logger as Test.Logger) as Boolean {
        var syncState = new SyncState();
        Test.assertEqualMessage(syncState.isPlaylistSelected("pl_1"), false, "Initial playlist should not be selected");

        syncState.addPlaylist("pl_1");
        Test.assertEqualMessage(syncState.isPlaylistSelected("pl_1"), true, "Playlist pl_1 should be selected after add");

        syncState.removePlaylist("pl_1");
        Test.assertEqualMessage(syncState.isPlaylistSelected("pl_1"), false, "Playlist pl_1 should not be selected after remove");

        syncState.togglePlaylist("pl_2");
        Test.assertEqualMessage(syncState.isPlaylistSelected("pl_2"), true, "Playlist pl_2 should be selected after toggle on");

        syncState.togglePlaylist("pl_2");
        Test.assertEqualMessage(syncState.isPlaylistSelected("pl_2"), false, "Playlist pl_2 should not be selected after toggle off");

        return true;
    }

    // Tier 2: Test track deserialization robustness when titles contain pipe characters
    (:test)
    static function testTrackDeserializationWithPipes(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var playlistUuid = "abcdef1234567890abcdef1234567890";

        var standardRecord = "trk1|srv1|Normal Episode|Podcast Album|Artist Name|180|1024|" + playlistUuid;
        var pipedRecord = "trk2|srv2|Show #42 | Special Guest Interview|Podcast Album|Artist Name|240|2048|" + playlistUuid;

        var encoded = standardRecord + "\n" + pipedRecord;
        Application.Storage.setValue("synced_tracks_str", encoded);

        var tracks = storage.loadSyncedTracks();
        Test.assertEqualMessage(tracks.size(), 2, "Expected 2 tracks loaded");

        var t1 = tracks[0] as JellyfinTrack;
        Test.assertEqualMessage(t1.name, "Normal Episode", "Track 1 name mismatch");
        Test.assertEqualMessage(t1.durationSeconds, 180, "Track 1 duration mismatch");
        Test.assertEqualMessage(t1.downloadSize, 1024, "Track 1 size mismatch");
        Test.assertEqualMessage(t1.playlistId, playlistUuid, "Track 1 playlistId mismatch");

        var t2 = tracks[1] as JellyfinTrack;
        Test.assertEqualMessage(t2.name, "Show #42 Special Guest Interview", "Track 2 name mismatch");
        Test.assertEqualMessage(t2.durationSeconds, 240, "Track 2 duration mismatch");
        Test.assertEqualMessage(t2.downloadSize, 2048, "Track 2 size mismatch");
        Test.assertEqualMessage(t2.playlistId, playlistUuid, "Track 2 playlistId should be playlist UUID, not 0");

        return true;
    }

    // Tier 2: Test auto-healing of legacy corrupted '0' playlist IDs
    (:test)
    static function testCorruptedPlaylistIdHealing(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var playlistUuid = "podcasts_uuid_12345";

        var syncState = new SyncState();
        syncState.addPlaylist(playlistUuid);
        storage.saveSyncState(syncState);

        var corruptedRecord = "trk_corrupt|srv_c|Corrupted Title|Album|Artist|300|4096|0";
        Application.Storage.setValue("synced_tracks_str", corruptedRecord);

        var tracks = storage.loadSyncedTracks();
        Test.assertEqualMessage(tracks.size(), 1, "Expected 1 track loaded");

        var t = tracks[0] as JellyfinTrack;
        Test.assertEqualMessage(t.playlistId, playlistUuid, "Corrupted playlistId '0' should be auto-healed to active playlist UUID");

        return true;
    }

    // Tier 2: Test reconcileSyncedTracks updates existing tracks' playlistId and metadata from pendingTracks
    (:test)
    static function testReconcileUpdatesTrackMetadataAndPlaylistId(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var podcastsUuid = "podcasts_guid_123456789";

        var track1 = "trk1|srv1|Episode 1|Album|Artist|180|1024|0";
        var track2 = "trk2|srv2|Episode 2 | Guest|Album|Artist|240|2048|other_playlist_id";
        Application.Storage.setValue("synced_tracks_str", track1 + "\n" + track2);

        var pending = [
            {
                "id" => "trk1",
                "serverId" => "srv1",
                "name" => "Episode 1",
                "albumName" => "Album",
                "artistName" => "Artist",
                "durationSeconds" => 180,
                "downloadSize" => 1024,
                "playlistId" => podcastsUuid
            },
            {
                "id" => "trk2",
                "serverId" => "srv2",
                "name" => "Episode 2 Guest",
                "albumName" => "Album",
                "artistName" => "Artist",
                "durationSeconds" => 240,
                "downloadSize" => 2048,
                "playlistId" => podcastsUuid
            }
        ];

        storage.reconcileSyncedTracks(pending, [podcastsUuid]);

        var updated = storage.loadSyncedTracks();
        Test.assertEqualMessage(updated.size(), 2, "Expected 2 tracks kept after reconcile");

        var u1 = updated[0] as JellyfinTrack;
        var u2 = updated[1] as JellyfinTrack;
        Test.assertEqualMessage(u1.playlistId, podcastsUuid, "Track 1 should be updated to podcastsUuid");
        Test.assertEqualMessage(u2.playlistId, podcastsUuid, "Track 2 should be updated to podcastsUuid");

        return true;
    }

    // Tier 2: Test PlaybackLibrary retains distinct playlists even when only single playlist is selected for sync
    (:test)
    static function testPlaybackLibraryRetainsMultiplePlaylistsWithSingleSyncSelection(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var podcastsUuid = "podcasts_uuid_99999";
        var testUuid = "test_uuid_00000";

        storage.savePlaylists([
            new JellyfinPlaylist(testUuid, "_test", 3),
            new JellyfinPlaylist(podcastsUuid, "podcasts", 21)
        ]);

        var syncState = new SyncState();
        syncState.addPlaylist(podcastsUuid);
        storage.saveSyncState(syncState);

        var trackRecord = "t1|s1|Ep 1|Alb|Art|100|1000|" + podcastsUuid + "\n" +
                          "t2|s2|Ep 2|Alb|Art|200|2000|" + podcastsUuid + "\n" +
                          "t3|s3|Ep 3 | Pipe Title|Alb|Art|300|3000|" + testUuid;
        Application.Storage.setValue("synced_tracks_str", trackRecord);

        var data = PlaybackLibrary.loadPlaylistsAndHeal(storage);
        var playlists = data["playlists"] as Array;
        Test.assertEqualMessage(playlists.size(), 2, "PlaybackLibrary should return both playlists that have tracks");

        var pl1 = playlists[0] as Dictionary;
        var pl2 = playlists[1] as Dictionary;
        Test.assertEqualMessage(pl1["id"], podcastsUuid, "First playlist should be podcastsUuid");
        Test.assertEqualMessage(pl1["name"], "podcasts", "First playlist name should be 'podcasts'");
        Test.assertEqualMessage(pl1["trackCount"], 2, "First playlist should count 2 tracks");
        Test.assertEqualMessage(pl2["id"], testUuid, "Second playlist should be testUuid");
        Test.assertEqualMessage(pl2["name"], "_test", "Second playlist name should be '_test'");
        Test.assertEqualMessage(pl2["trackCount"], 1, "Second playlist should count 1 track");

        var tracks = data["tracks"] as Array;
        Test.assertEqualMessage(tracks.size(), 3, "All 3 tracks should be preserved");

        return true;
    }

    // Tier 2: Test PlaybackLibrary heals orphaned '0' tracks when single valid playlist exists
    (:test)
    static function testPlaybackLibraryDominantPlaylistHealingWithoutSelectedIds(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var podcastsUuid = "podcasts_uuid_99999";
        var testUuid = "test_uuid_00000";

        storage.savePlaylists([
            new JellyfinPlaylist(testUuid, "_test", 0),
            new JellyfinPlaylist(podcastsUuid, "podcasts", 21)
        ]);

        var syncState = new SyncState();
        storage.saveSyncState(syncState);

        var trackRecord = "t1|s1|Ep 1|Alb|Art|100|1000|" + podcastsUuid + "\n" +
                          "t2|s2|Ep 2|Alb|Art|200|2000|" + podcastsUuid + "\n" +
                          "t3|s3|Ep 3|Alb|Art|250|2500|" + podcastsUuid + "\n" +
                          "t4|s4|Ep 4 | Pipe Guest|Alb|Art|300|3000|0";
        Application.Storage.setValue("synced_tracks_str", trackRecord);

        var data = PlaybackLibrary.loadPlaylistsAndHeal(storage);
        var playlists = data["playlists"] as Array;
        Test.assertEqualMessage(playlists.size(), 1, "PlaybackLibrary should return exactly 1 playlist");

        var pl = playlists[0] as Dictionary;
        Test.assertEqualMessage(pl["name"], "podcasts", "Playlist name should be 'podcasts'");
        Test.assertEqualMessage(pl["id"], podcastsUuid, "Playlist id should be podcastsUuid");

        var tracks = data["tracks"] as Array;
        Test.assertEqualMessage(tracks.size(), 4, "All 4 tracks should be preserved");
        for (var i = 0; i < tracks.size(); i++) {
            var t = tracks[i] as JellyfinTrack;
            Test.assertEqualMessage(t.playlistId, podcastsUuid, "All tracks should be unified to podcastsUuid");
        }

        return true;
    }

    // Tier 2: Test PlaybackLibrary removal operations bump revision and clamp pointer
    (:test)
    static function testPlaybackLibraryRemovalAndClamping(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var syncState = new SyncState();
        syncState.addPlaylist("pl_a");
        syncState.addPlaylist("pl_b");
        storage.saveSyncState(syncState);

        Application.Storage.setValue(
            "synced_tracks_str",
            "t1|s1|Song 1|Alb|Art|100|1000|pl_a\nt2|s2|Song 2|Alb|Art|100|1000|pl_a\nt3|s3|Song 3|Alb|Art|100|1000|pl_b"
        );
        storage.savePlaybackTrackSelection(1);

        var revBefore = getApp().getLibraryRevision();
        var removedTrack = PlaybackLibrary.removeTrackAt(storage, "pl_a", 1);
        Test.assertEqualMessage(removedTrack, true, "removeTrackAt should succeed");
        Test.assertMessage(getApp().getLibraryRevision() > revBefore, "removeTrackAt should bump library revision");
        Test.assertEqualMessage(storage.getPlaybackTrackSelection(), 0, "Removing last filtered track clamps pointer to 0");

        var remaining = PlaybackLibrary.getTracksForPlaylist(storage.loadSyncedTracks(), "pl_a");
        Test.assertEqualMessage(remaining.size(), 1, "Only 1 track should remain in pl_a");

        PlaybackLibrary.removePlaylist(storage, "pl_a");
        var remainingA = PlaybackLibrary.getTracksForPlaylist(storage.loadSyncedTracks(), "pl_a");
        var remainingB = PlaybackLibrary.getTracksForPlaylist(storage.loadSyncedTracks(), "pl_b");
        Test.assertEqualMessage(remainingA.size(), 0, "pl_a tracks should be removed");
        Test.assertEqualMessage(remainingB.size(), 1, "pl_b track should remain intact");

        return true;
    }

    // Tier 2: Test safe null handling on corrupt / malformed track and playlist records
    (:test)
    static function testStorageSafeNullHandlingOnCorruptRecords(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();

        Application.Storage.setValue("cached_playlists", "pl1|Name Without Count\npl2|Name With Pipe | Extra|not_a_num\npl3|Normal|15");
        var pls = storage.loadPlaylists();
        Test.assertEqualMessage(pls.size(), 3, "All 3 playlists should load without throwing");
        Test.assertEqualMessage((pls[0] as JellyfinPlaylist).trackCount, 0, "Non-numeric/missing count defaults to 0");
        Test.assertEqualMessage((pls[1] as JellyfinPlaylist).trackCount, 0, "Non-numeric count defaults to 0");
        Test.assertEqualMessage((pls[2] as JellyfinPlaylist).trackCount, 15, "Normal count is parsed");

        Application.Storage.setValue("synced_tracks_str", "t1|s1|Track 1|Alb1|Art1|100|1000|pl1\nt2|s2|Track | With | Multiple | Pipes|Alb2|Art2|200|2000|pl2\nt3|s3|Short Track|Alb3|Art3|300");
        var tracks = storage.loadSyncedTracks();
        Test.assertMessage(tracks.size() >= 2, "Tracks should be loaded without throwing UnexpectedTypeException");

        storage.reconcileSyncedTracks([], ["pl1"]);
        var remaining = storage.loadSyncedTracks();
        var foundPl2 = false;
        for (var i = 0; i < remaining.size(); i++) {
            var t = remaining[i] as JellyfinTrack;
            if (t.playlistId.equals("pl2")) {
                foundPl2 = true;
            }
        }
        Test.assertEqualMessage(foundPl2, true, "Unselected playlist pl2 tracks must be retained during reconcile");

        return true;
    }

    // Tier 2: Test QrPairingView preserves remaining time, auto-polls on interval, stops on timeout, and SyncFlowController completion clears progress
    (:test)
    static function testWizardQrReconstructionAndSyncCompletionState(logger as Test.Logger) as Boolean {
        var now = Toybox.System.getTimer();
        var earlier = now - 5000;
        var qrView = new QrPairingView("AB0CD1", 300, earlier);
        var rem = qrView.getRemainingSeconds();
        Test.assertMessage(rem <= 296 && rem >= 290, "QrPairingView should preserve elapsed time from startTime, got " + rem);

        var pollCb = new MockQrPollCallback();
        qrView.setPollCallback(pollCb.method(:onPoll));
        qrView.onTick();
        qrView.onTick();
        Test.assertEqualMessage(pollCb.count, 0, "QrPairingView should not poll before POLL_INTERVAL_SECONDS ticks");
        qrView.onTick();
        Test.assertEqualMessage(pollCb.count, 1, "QrPairingView should trigger poll on tick 3");
        for (var i = 0; i < QrPairingView.POLL_INTERVAL_SECONDS; i++) {
            qrView.onTick();
        }
        Test.assertEqualMessage(pollCb.count, 2, "QrPairingView should trigger second poll after next interval");

        var expiredQr = new QrPairingView("AB0CD1", 1, now - 5000);
        var expiredCb = new MockQrPollCallback();
        expiredQr.setPollCallback(expiredCb.method(:onPoll));
        for (var j = 0; j < QrPairingView.POLL_INTERVAL_SECONDS; j++) {
            expiredQr.onTick();
        }
        Test.assertEqualMessage(expiredQr.isTimedOut(), true, "Expired QrPairingView should report timed out");
        Test.assertEqualMessage(expiredCb.count, 0, "Expired QrPairingView must not invoke poll callback");

        var storage = new StorageManager();
        storage.saveSyncProgressDict({
            "phase" => "complete",
            "total" => 2,
            "current" => 2,
            "percent" => 100
        });
        var ctrl = new SyncFlowController();
        ctrl.setShowPlaybackOnFinish(true);
        Test.assertEqualMessage(ctrl.shouldShowPlaybackOnFinish(), true, "SyncFlowController should preserve showPlaybackOnFinish flag");

        storage.clearSyncProgress();
        return true;
    }

    // Tier 2: Test PlaybackPlaylistsMenu unconfigured, empty-library, and populated states
    (:test)
    static function testPlaybackPlaylistsMenuStates(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        Application.Storage.deleteValue("jellyfin_token");
        storage.clearSyncedTracks();

        var unauthMenu = new PlaybackPlaylistsMenu();
        Test.assertMessage(unauthMenu.findItemById(:connect) != -1, "Unauthenticated Playlists menu should show :connect");
        Test.assertMessage(unauthMenu.findItemById(:about) != -1, "Unauthenticated Playlists menu should show :about");
        Test.assertEqualMessage(unauthMenu.findItemById(:options), -1, "Unauthenticated Playlists menu should not show :options");

        storage.setAuthToken("tok_test_1");
        var emptyMenu = new PlaybackPlaylistsMenu();
        Test.assertMessage(emptyMenu.findItemById(:sync) != -1, "Empty authenticated Playlists menu should show :sync");
        Test.assertMessage(emptyMenu.findItemById(:options) != -1, "Empty authenticated Playlists menu should show :options");

        storage.savePlaylists([new JellyfinPlaylist("pl_pop", "Running Mix", 1)]);
        Application.Storage.setValue("synced_tracks_str", "t1|s1|Song One|Alb|Art|120|1024|pl_pop");
        var popMenu = new PlaybackPlaylistsMenu();
        Test.assertMessage(popMenu.findItemById("pl_0") != -1, "Populated Playlists menu should include playlist item pl_0");
        Test.assertMessage(popMenu.findItemById(:options) != -1, "Populated Playlists menu should include :options");
        Test.assertEqualMessage(popMenu.findItemById(:sync), -1, "Populated Playlists menu must not duplicate :sync");

        Application.Storage.deleteValue("jellyfin_token");
        storage.clearSyncedTracks();
        return true;
    }

    // Tier 2: Test PlaylistTracksMenu 40-track pagination and action rows
    (:test)
    static function testPlaylistTracksMenuPagination(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        var encoded = "";
        for (var i = 0; i < 45; i++) {
            if (i > 0) {
                encoded = encoded + "\n";
            }
            encoded = encoded + "id_" + i + "|srv_" + i + "|Track " + i + "|Alb|Art|180|1000|pl_big";
        }
        Application.Storage.setValue("synced_tracks_str", encoded);
        storage.savePlaybackTrackSelection(0);

        var page0 = new PlaylistTracksMenu("pl_big", "Big List", 0);
        Test.assertEqualMessage(page0.findItemById(:prev_page), -1, "Page 0 must not have :prev_page");
        Test.assertMessage(page0.findItemById("trk_0") != -1, "Page 0 should include trk_0");
        Test.assertMessage(page0.findItemById("trk_39") != -1, "Page 0 should include trk_39");
        Test.assertEqualMessage(page0.findItemById("trk_40"), -1, "Page 0 must not include trk_40");
        Test.assertMessage(page0.findItemById(:next_page) != -1, "Page 0 should include :next_page");
        Test.assertMessage(page0.findItemById(:remove_track) != -1, "Page 0 should include :remove_track");
        Test.assertMessage(page0.findItemById(:remove_playlist) != -1, "Page 0 should include :remove_playlist");

        var page1 = new PlaylistTracksMenu("pl_big", "Big List", 40);
        Test.assertMessage(page1.findItemById(:prev_page) != -1, "Page 1 should include :prev_page");
        Test.assertMessage(page1.findItemById("trk_40") != -1, "Page 1 should include trk_40");
        Test.assertMessage(page1.findItemById("trk_44") != -1, "Page 1 should include trk_44");
        Test.assertEqualMessage(page1.findItemById(:next_page), -1, "Last page must not have :next_page");

        storage.clearSyncedTracks();
        return true;
    }

    // Tier 2: Test OptionsMenu item visibility when unconfigured vs configured and onConfirmClear
    (:test)
    static function testOptionsMenuConfiguredStates(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        Application.Storage.deleteValue("jellyfin_server");
        Application.Storage.deleteValue("jellyfin_token");
        Application.Storage.deleteValue("jellyfin_username");
        Application.Storage.deleteValue("jellyfin_password");

        var uncfgMenu = new OptionsMenu();
        Test.assertEqualMessage(uncfgMenu.findItemById(:sync), -1, "Unconfigured OptionsMenu must hide :sync");
        Test.assertMessage(uncfgMenu.findItemById(:mode_podcast) != -1, "OptionsMenu must show :mode_podcast");
        Test.assertMessage(uncfgMenu.findItemById(:settings) != -1, "OptionsMenu must show :settings");
        Test.assertMessage(uncfgMenu.findItemById(:clear) != -1, "OptionsMenu must show :clear");
        Test.assertMessage(uncfgMenu.findItemById(:about) != -1, "OptionsMenu must show :about");

        storage.setServer("https://jellyfin.example.com");
        storage.setAuthToken("tok_cfg");
        var cfgMenu = new OptionsMenu();
        Test.assertMessage(cfgMenu.findItemById(:sync) != -1, "Configured OptionsMenu must show :sync");

        Application.Storage.setValue("synced_tracks_str", "t1|s1|Song 1|Alb|Art|100|1000|pl_1");
        var revBefore = getApp().getLibraryRevision();
        var delegate = new OptionsMenuDelegate(cfgMenu);
        delegate.onConfirmClear();
        Test.assertEqualMessage(storage.loadSyncedTracks().size(), 0, "onConfirmClear should wipe synced tracks");
        Test.assertMessage(getApp().getLibraryRevision() > revBefore, "onConfirmClear should bump library revision");

        Application.Storage.deleteValue("jellyfin_server");
        Application.Storage.deleteValue("jellyfin_token");
        return true;
    }

    // Tier 2: Test OptionsMenu :quick_sync visibility tied to selected playlists lifecycle
    (:test)
    static function testOptionsMenuQuickSyncVisibility(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        storage.clearDownloads();
        Application.Storage.deleteValue("jellyfin_server");
        Application.Storage.deleteValue("jellyfin_token");
        Application.Storage.deleteValue("jellyfin_username");
        Application.Storage.deleteValue("jellyfin_password");

        // Unconfigured with selected playlists must still hide :quick_sync and :sync
        var preState = new SyncState();
        preState.addPlaylist("pl_q1");
        storage.saveSyncState(preState);
        var uncfgMenu = new OptionsMenu();
        Test.assertEqualMessage(uncfgMenu.findItemById(:quick_sync), -1, "Unconfigured OptionsMenu must hide :quick_sync");
        Test.assertEqualMessage(uncfgMenu.findItemById(:sync), -1, "Unconfigured OptionsMenu must hide :sync");

        // Configured with selected playlists must show :quick_sync alongside :sync
        storage.setServer("https://jellyfin.example.com");
        storage.setAuthToken("tok_qsync");
        var cfgSelectedMenu = new OptionsMenu();
        Test.assertMessage(cfgSelectedMenu.findItemById(:quick_sync) != -1, "Configured OptionsMenu with selected playlists must show :quick_sync");
        Test.assertMessage(cfgSelectedMenu.findItemById(:sync) != -1, "Configured OptionsMenu with selected playlists must show :sync");

        // Add a second playlist, then remove one -> :quick_sync remains visible while 1 is still selected
        preState.addPlaylist("pl_q2");
        storage.saveSyncState(preState);
        Application.Storage.setValue("synced_tracks_str", "t1|s1|Song 1|Alb|Art|120|1000|pl_q1\nt2|s2|Song 2|Alb|Art|120|1000|pl_q2");
        PlaybackLibrary.removePlaylist(storage, "pl_q1");
        var oneLeftMenu = new OptionsMenu();
        Test.assertMessage(oneLeftMenu.findItemById(:quick_sync) != -1, "OptionsMenu must keep :quick_sync while at least 1 playlist remains selected");

        // Remove last selected playlist -> :quick_sync must disappear
        PlaybackLibrary.removePlaylist(storage, "pl_q2");
        var noneLeftMenu = new OptionsMenu();
        Test.assertEqualMessage(noneLeftMenu.findItemById(:quick_sync), -1, "OptionsMenu must hide :quick_sync when all selected playlists are removed");
        Test.assertMessage(noneLeftMenu.findItemById(:sync) != -1, "OptionsMenu must still show :sync when configured with 0 selected");

        // Clear downloads clears sync_state and hides :quick_sync
        var reAdded = new SyncState();
        reAdded.addPlaylist("pl_q3");
        storage.saveSyncState(reAdded);
        Test.assertMessage((new OptionsMenu()).findItemById(:quick_sync) != -1, "OptionsMenu should show :quick_sync when pl_q3 is selected");
        PlaybackLibrary.clearDownloads(storage);
        Test.assertEqualMessage((new OptionsMenu()).findItemById(:quick_sync), -1, "clearDownloads must clear selected playlists and hide :quick_sync");

        Application.Storage.deleteValue("jellyfin_server");
        Application.Storage.deleteValue("jellyfin_token");
        storage.clearSyncedTracks();
        return true;
    }

    // Tier 2: Test Quick Sync skips preview screen, reconciles directly, and preserves error phase on stop
    (:test)
    static function testQuickSyncFlowAndErrorReporting(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        storage.clearDownloads();
        storage.setServer("https://jellyfin.example.com");
        storage.setAuthToken("tok_qflow");

        // Empty selection guard keeps Quick Sync mode without starting network calls
        var ctrl = new SyncFlowController();
        Test.assertEqualMessage(ctrl.isQuickSync(), false, "New SyncFlowController should default isQuickSync to false");
        ctrl.startQuickSync(false);
        Test.assertEqualMessage(ctrl.isQuickSync(), true, "startQuickSync should set isQuickSync to true");

        // When _quickSync is active and 0 new tracks fetched, onAllForegroundTracksFetched skips ReadyToSync menu
        Application.Storage.setValue("synced_tracks_str", "t_q1|s_q1|Existing Track|Alb|Art|100|1000|0");
        var syncState = new SyncState();
        syncState.addPlaylist("pl_quick");
        storage.saveSyncState(syncState);
        storage.initPendingSyncTracks();
        storage.appendPendingSyncTracks([{
            "id" => "t_q1",
            "serverId" => "s_q1",
            "name" => "Existing Track Updated",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 100,
            "downloadSize" => 1000,
            "playlistId" => "pl_quick"
        }]);

        var revBefore = getApp().getLibraryRevision();
        ctrl.onAllForegroundTracksFetched();
        Test.assertEqualMessage(getApp().consumeReturnToPlaylists(), true, "Quick Sync 0-new-track completion should mark return to playlists");
        Test.assertEqualMessage(storage.loadPendingSyncTracks().size(), 0, "Quick Sync 0-new-track completion should clear pending tracks");
        Test.assertMessage(storage.loadSyncProgressDict() == null, "Quick Sync 0-new-track completion should clear progress dict");
        Test.assertMessage(getApp().getLibraryRevision() > revBefore, "Quick Sync 0-new-track completion should bump library revision");
        var reconciled = storage.loadSyncedTracks();
        Test.assertEqualMessage(reconciled.size(), 1, "Reconciled track should remain");
        Test.assertEqualMessage((reconciled[0] as JellyfinTrack).name, "Existing Track Updated", "Quick Sync reconcile should update track metadata");

        // Verify background OpenPlayerSyncDelegate records error phase and onStopSync preserves terminal error/complete
        var syncDelegate = new OpenPlayerSyncDelegate();
        syncDelegate.onReAuthResult(401, null);
        var errProg = storage.loadSyncProgressDict();
        Test.assertMessage(errProg != null, "Failed background re-auth must persist sync_progress");
        Test.assertEqualMessage((errProg as Dictionary)["phase"] as String, "error", "Failed background re-auth must set phase=error");
        Test.assertEqualMessage((errProg as Dictionary)["errorCode"] as Number, 401, "Failed background re-auth must record errorCode=401");

        syncDelegate.onStopSync();
        var afterStopErr = storage.loadSyncProgressDict();
        Test.assertEqualMessage((afterStopErr as Dictionary)["phase"] as String, "error", "onStopSync must not overwrite terminal error phase with cancelled");

        storage.saveSyncProgressDict({"phase" => "complete", "total" => 2, "failed" => 0});
        syncDelegate.onStopSync();
        var afterStopComplete = storage.loadSyncProgressDict();
        Test.assertEqualMessage((afterStopComplete as Dictionary)["phase"] as String, "complete", "onStopSync must not overwrite terminal complete phase");

        storage.clearSyncProgress();
        syncDelegate.onStopSync();
        var afterStopActive = storage.loadSyncProgressDict();
        Test.assertEqualMessage((afterStopActive as Dictionary)["phase"] as String, "cancelled", "onStopSync should record cancelled when not already complete or error");

        storage.clearSyncProgress();
        storage.clearDownloads();
        Application.Storage.deleteValue("jellyfin_server");
        Application.Storage.deleteValue("jellyfin_token");
        return true;
    }

    // Tier 2: Test PlaybackLibrary.formatDuration, shared-title safety, and clearDownloads
    (:test)
    static function testPlaybackLibraryDurationSharedTitleAndClear(logger as Test.Logger) as Boolean {
        Test.assertEqualMessage(PlaybackLibrary.formatDuration(0), "", "0s should return empty string");
        Test.assertEqualMessage(PlaybackLibrary.formatDuration(-5), "", "Negative duration should return empty string");
        Test.assertEqualMessage(PlaybackLibrary.formatDuration(5), "0:05", "5s should pad seconds");
        Test.assertEqualMessage(PlaybackLibrary.formatDuration(65), "1:05", "65s should format 1:05");
        Test.assertEqualMessage(PlaybackLibrary.formatDuration(3661), "61:01", "3661s should format 61:01");

        var storage = new StorageManager();
        Application.Storage.setValue(
            "synced_tracks_str",
            "t1|s1|Shared Track|Alb|Art|120|1000|pl_a\nt2|s2|Shared Track|Alb|Art|120|1000|pl_b"
        );
        Test.assertEqualMessage(PlaybackLibrary.removeTrackAt(storage, "pl_a", 0), true, "Removing Shared Track from pl_a should succeed");
        var remA = PlaybackLibrary.getTracksForPlaylist(storage.loadSyncedTracks(), "pl_a");
        var remB = PlaybackLibrary.getTracksForPlaylist(storage.loadSyncedTracks(), "pl_b");
        Test.assertEqualMessage(remA.size(), 0, "pl_a should have 0 tracks left");
        Test.assertEqualMessage(remB.size(), 1, "pl_b copy of Shared Track must remain intact");

        var revBefore = getApp().getLibraryRevision();
        PlaybackLibrary.clearDownloads(storage);
        Test.assertEqualMessage(storage.loadSyncedTracks().size(), 0, "clearDownloads should remove all synced tracks");
        Test.assertMessage(getApp().getLibraryRevision() > revBefore, "clearDownloads should bump library revision");

        return true;
    }

    // Tier 2: Test SyncFlowController cached playlist fallback and 0-track no-op reconcile
    (:test)
    static function testSyncControllerFallbackAndNoOpReconcile(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        Application.Storage.deleteValue("cached_playlists");
        storage.savePendingPlaylistIds("p1,p2");
        storage.savePendingPlaylistNames("First List|Second List");
        storage.savePendingPlaylistResponseCode(200);

        var ctrl = new SyncFlowController();
        var fallback = ctrl.loadPlaylistsFallback();
        Test.assertEqualMessage(fallback.size(), 2, "loadPlaylistsFallback should reconstruct 2 playlists from pending cache");
        Test.assertEqualMessage((fallback[0] as JellyfinPlaylist).name, "First List", "First fallback name mismatch");
        Test.assertEqualMessage((fallback[1] as JellyfinPlaylist).id, "p2", "Second fallback id mismatch");

        Application.Storage.setValue("synced_tracks_str", "t_keep|s1|Episode 1|Alb|Art|100|1000|other_pl");
        var syncState = new SyncState();
        syncState.addPlaylist("p1");
        storage.saveSyncState(syncState);

        storage.initPendingSyncTracks();
        storage.appendPendingSyncTracks([{
            "id" => "t_keep",
            "serverId" => "s1",
            "name" => "Episode 1",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 100,
            "downloadSize" => 1000,
            "playlistId" => "p1"
        }]);

        var revBefore = getApp().getLibraryRevision();
        ctrl.confirmStartDownload(0);
        Test.assertEqualMessage(getApp().consumeReturnToPlaylists(), true, "0-track no-op sync from Options should mark return to playlists");
        Test.assertEqualMessage(getApp().consumeReturnToPlaylists(), false, "consumeReturnToPlaylists should clear the flag after first read");
        getApp().markReturnToPlaylists();
        var optionsCheck = new OptionsMenu();
        Test.assertMessage(optionsCheck.findItemById(:mode_podcast) != -1, "OptionsMenu should build");
        Test.assertEqualMessage(getApp().consumeReturnToPlaylists(), false, "Constructing OptionsMenu should clear any stale return-to-playlists flag");
        Test.assertEqualMessage(storage.loadPendingSyncTracks().size(), 0, "0-track no-op sync should clear pending tracks");
        Test.assertMessage(storage.loadSyncProgressDict() == null, "0-track no-op sync should clear sync progress");
        Test.assertMessage(getApp().getLibraryRevision() > revBefore, "0-track no-op sync should bump library revision");
        var healed = storage.loadSyncedTracks();
        Test.assertEqualMessage(healed.size(), 1, "Existing track should remain after no-op reconcile");
        Test.assertEqualMessage((healed[0] as JellyfinTrack).playlistId, "p1", "No-op reconcile should update playlistId to p1");

        storage.clearSyncedTracks();
        Application.Storage.deleteValue("pending_response_code");
        Application.Storage.deleteValue("pending_playlist_ids");
        Application.Storage.deleteValue("pending_playlist_names");
        return true;
    }

    // Tier 2: Test OpenPlayerApp repeat/shuffle persistence and ContentIterator PlaybackProfile controls
    (:test)
    static function testContentIteratorProfileAndAppRepeatShuffle(logger as Test.Logger) as Boolean {
        var app = getApp();
        var storage = new StorageManager();

        app.setShuffle(true);
        Test.assertEqualMessage(app.getShuffle(), true, "setShuffle(true) should update app state");
        Test.assertEqualMessage(storage.getShuffle(), true, "setShuffle(true) should persist to storage");
        app.setShuffle(false);
        Test.assertEqualMessage(app.getShuffle(), false, "setShuffle(false) should reset app state");

        storage.saveRepeatMode(Media.REPEAT_MODE_OFF);
        while (app.getRepeatMode() != Media.REPEAT_MODE_OFF) {
            app.cycleRepeatMode();
        }
        Test.assertEqualMessage(app.cycleRepeatMode(), Media.REPEAT_MODE_ONE, "OFF should cycle to REPEAT_MODE_ONE");
        Test.assertEqualMessage(app.cycleRepeatMode(), Media.REPEAT_MODE_ALL, "ONE should cycle to REPEAT_MODE_ALL");
        Test.assertEqualMessage(app.cycleRepeatMode(), Media.REPEAT_MODE_OFF, "ALL should cycle back to REPEAT_MODE_OFF");

        var iter = new OpenPlayerContentIterator();
        app.setMode("music");
        var musicProf = iter.getPlaybackProfile();
        Test.assertMessage(musicProf != null, "Music PlaybackProfile should not be null");
        var mCtrls = (musicProf as Media.PlaybackProfile).playbackControls as Array;
        var hasShuffle = false;
        var hasSkipFwd = false;
        for (var i = 0; i < mCtrls.size(); i++) {
            if (mCtrls[i] == Media.PLAYBACK_CONTROL_SHUFFLE) { hasShuffle = true; }
            if (mCtrls[i] == Media.PLAYBACK_CONTROL_SKIP_FORWARD) { hasSkipFwd = true; }
        }
        Test.assertEqualMessage(hasShuffle, true, "Music mode profile must include PLAYBACK_CONTROL_SHUFFLE");
        Test.assertEqualMessage(hasSkipFwd, false, "Music mode profile must omit PLAYBACK_CONTROL_SKIP_FORWARD");

        app.setMode("podcast");
        var podProf = iter.getPlaybackProfile();
        Test.assertMessage(podProf != null, "Podcast PlaybackProfile should not be null");
        var pCtrls = (podProf as Media.PlaybackProfile).playbackControls as Array;
        var podHasShuffle = false;
        var podHasSkipFwd = false;
        for (var j = 0; j < pCtrls.size(); j++) {
            if (pCtrls[j] == Media.PLAYBACK_CONTROL_SHUFFLE) { podHasShuffle = true; }
            if (pCtrls[j] == Media.PLAYBACK_CONTROL_SKIP_FORWARD) { podHasSkipFwd = true; }
        }
        Test.assertEqualMessage(podHasSkipFwd, true, "Podcast mode profile must include PLAYBACK_CONTROL_SKIP_FORWARD");
        Test.assertEqualMessage(podHasShuffle, false, "Podcast mode profile must omit PLAYBACK_CONTROL_SHUFFLE");

        app.setMode("music");
        return true;
    }

    // Tier 2: Test StorageManager chunked pending tracks append/load and Auto vs explicit bitrate logic
    (:test)
    static function testStoragePendingChunkingAndAutoBitrate(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        storage.initPendingSyncTracks();
        storage.appendPendingSyncTracks([
            {
                "id" => "pt1",
                "serverId" => "ps1",
                "name" => "Chunk One",
                "albumName" => "Alb1",
                "artistName" => "Art1",
                "durationSeconds" => 210,
                "downloadSize" => 4096,
                "playlistId" => "pl_x"
            }
        ]);
        storage.appendPendingSyncTracks([
            {
                "id" => "pt2",
                "serverId" => "ps2",
                "name" => "Chunk | Two",
                "albumName" => "Alb2",
                "artistName" => "Art2",
                "durationSeconds" => 1500,
                "downloadSize" => 8192,
                "playlistId" => "pl_y"
            }
        ]);

        var loaded = storage.loadPendingSyncTracks();
        Test.assertEqualMessage(loaded.size(), 2, "Expected 2 pending tracks across chunked appends");
        var d0 = loaded[0] as Dictionary;
        var d1 = loaded[1] as Dictionary;
        Test.assertEqualMessage(d0["id"], "pt1", "Pending track 0 id mismatch");
        Test.assertEqualMessage(d1["name"], "Chunk Two", "Pending track 1 pipe sanitization mismatch");
        Test.assertEqualMessage(d1["playlistId"], "pl_y", "Pending track 1 playlistId mismatch");

        storage.clearPendingSyncTracks();
        Test.assertEqualMessage(storage.loadPendingSyncTracks().size(), 0, "clearPendingSyncTracks should empty pending store");

        Application.Properties.setValue("audio_bitrate", 0);
        Test.assertEqualMessage(storage.getPreferredBitrate(600), 256000, "Auto bitrate for <=20min track should be 256000");
        Test.assertEqualMessage(storage.getPreferredBitrate(1800), 128000, "Auto bitrate for >20min track should be 128000");

        Application.Properties.setValue("audio_bitrate", 192);
        Test.assertEqualMessage(storage.getPreferredBitrate(1800), 192000, "Explicit 192 bitrate should override duration heuristic");
        Application.Properties.setValue("audio_bitrate", 0);

        return true;
    }

    // Tier 2: Test root-view transition coordination, deferred Menu2 onShow/onHide lifecycle, and SettingsWizardFlow flags
    (:test)
    static function testRootReloadCoordinationAndMenu2DeferredLifecycle(logger as Test.Logger) as Boolean {
        var app = getApp();

        app.setRootActive(true);
        Test.assertEqualMessage(app.isRootActive(), true, "isRootActive should reflect setRootActive(true)");
        app.setRootActive(false);
        Test.assertEqualMessage(app.isRootActive(), false, "isRootActive should reflect setRootActive(false)");

        var dummyView = new WatchUi.Menu2({:title => "Pending"});
        var dummyDelegate = new WatchUi.Menu2InputDelegate();
        app.requestRootReload();
        app.setPendingRootScreen(dummyView, dummyDelegate);
        Test.assertEqualMessage(app.consumeRootReload(), false, "setPendingRootScreen should clear pending root reload flag");

        var pendingPair = app.consumePendingRootScreen();
        Test.assertMessage(pendingPair != null, "consumePendingRootScreen should return stored view/delegate pair");
        Test.assertMessage(app.consumePendingRootScreen() == null, "consumePendingRootScreen should clear stored pair on first read");

        app.setPendingRootScreen(dummyView, dummyDelegate);
        app.requestRootReload();
        Test.assertMessage(app.consumePendingRootScreen() == null, "requestRootReload should clear pending root screen");
        Test.assertEqualMessage(app.consumeRootReload(), true, "consumeRootReload should return true after requestRootReload");
        Test.assertEqualMessage(app.consumeRootReload(), false, "consumeRootReload should clear flag on first read");

        // Verify Menu2 subclasses schedule and cleanly cancel deferred timers in onShow/onHide
        var storage = new StorageManager();
        storage.setAuthToken("tok_menu2_test");
        Application.Storage.setValue("synced_tracks_str", "t1|s1|Song 1|Alb|Art|120|1024|pl_m2");

        var playlistsMenu = new PlaybackPlaylistsMenu();
        var optionsMenu = new OptionsMenu();
        var tracksMenu = new PlaylistTracksMenu("pl_m2", "Test List", 0);
        var removeMenu = new RemoveTrackMenu("pl_m2", 0);

        app.bumpLibraryRevision();
        playlistsMenu.onShow();
        playlistsMenu.onHide();

        optionsMenu.onShow();
        optionsMenu.onHide();

        tracksMenu.onShow();
        tracksMenu.onHide();

        tracksMenu.markPendingPop();
        tracksMenu.onShow();
        tracksMenu.onHide();

        removeMenu.markPendingPop();
        removeMenu.onShow();
        removeMenu.onHide();

        var flow = new SettingsWizardFlow();
        Test.assertEqualMessage(flow.shouldShowPlaybackOnFinish(), false, "Default showPlaybackOnFinish should be false");
        Test.assertEqualMessage(flow.shouldReturnToPlaybackOnCancel(), false, "Default returnToPlaybackOnCancel should be false");
        flow.setShowPlaybackOnFinish(true);
        flow.setReturnToPlaybackOnCancel(true);
        Test.assertEqualMessage(flow.shouldShowPlaybackOnFinish(), true, "setShowPlaybackOnFinish(true) should persist");
        Test.assertEqualMessage(flow.shouldReturnToPlaybackOnCancel(), true, "setReturnToPlaybackOnCancel(true) should persist");

        app.clearReturnToPlaylists();
        Application.Storage.deleteValue("jellyfin_token");
        storage.clearSyncedTracks();
        return true;
    }

    // Tier 2: Test chunked track storage migration, upsert, chunked sync planning/reconciliation, and cancel revision bump
    (:test)
    static function testChunkedStorageAndLowMemorySyncReconcile(logger as Test.Logger) as Boolean {
        var storage = new StorageManager();
        storage.clearSyncedTracks();
        storage.clearPendingSyncTracks();

        // 1. Legacy migration of 25 tracks -> 2 chunks (20 + 5) and removal of legacy key
        var legacy = "";
        for (var i = 0; i < 25; i++) {
            if (i > 0) {
                legacy = legacy + "\n";
            }
            var pid = (i == 0) ? "0" : ((i < 20) ? "pl_sel" : "pl_unsel");
            legacy = legacy + "tr_id_" + i + "|srv_" + i + "|Track " + i + "|Alb|Art|180|1024|" + pid;
        }
        Application.Storage.setValue("synced_tracks_str", legacy);

        Test.assertEqualMessage(storage.getSyncedTrackCount(), 25, "Legacy migration should count 25 synced tracks");
        Test.assertMessage(Application.Storage.getValue("synced_tracks_str") == null, "Legacy key must be removed after migration");
        Test.assertEqualMessage(Application.Storage.getValue("st_n") as Number, 2, "25 tracks must migrate into 2 chunks");
        Test.assertMessage(Application.Storage.getValue("st_0") != null, "Chunk st_0 must exist");
        Test.assertMessage(Application.Storage.getValue("st_1") != null, "Chunk st_1 must exist");

        // Verify PlaybackLibrary summary + orphan healing
        storage.savePlaylists([
            new JellyfinPlaylist("pl_sel", "Selected Mix", 19),
            new JellyfinPlaylist("pl_unsel", "Unselected Mix", 5)
        ]);
        var summaryBeforeHeal = storage.scanSyncedPlaylistSummary();
        Test.assertEqualMessage(summaryBeforeHeal["orphanCount"] as Number, 1, "Track 0 with pid=0 should count as 1 orphan");
        Test.assertEqualMessage(storage.healOrphanPlaylistIds("pl_sel"), true, "healOrphanPlaylistIds should repair orphan pid");
        var playlistsSummary = PlaybackLibrary.loadPlaylistsSummaryAndHeal(storage);
        Test.assertEqualMessage(playlistsSummary.size(), 2, "Summary should list both playlists");

        // 2. upsertSyncedTrack in-place update in chunk 0 + appends rolling over to chunk 2 (>40 tracks)
        storage.upsertSyncedTrack({
            "id" => "tr_id_0",
            "serverId" => "srv_0",
            "name" => "Track 0 Updated",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 180,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        Test.assertEqualMessage(storage.getSyncedTrackCount(), 25, "In-place upsert must not duplicate track count");
        var page0 = storage.loadSyncedTrackPageForPlaylist("pl_sel", 0, 10);
        var page0Tracks = page0["tracks"] as Array;
        Test.assertEqualMessage(page0["total"] as Number, 20, "pl_sel should have 20 tracks");
        Test.assertEqualMessage((page0Tracks[0] as JellyfinTrack).name, "Track 0 Updated", "In-place upsert should update track name");

        // Clamp page beyond end and test findTrackIndexByRefId
        var clampedPage = storage.loadSyncedTrackPageForPlaylist("pl_sel", 100, 10);
        Test.assertEqualMessage(clampedPage["pageStart"] as Number, 10, "Out-of-bounds pageStart should clamp to 10");
        Application.Storage.setValue("tr_tr_id_0", "ref_abc_0");
        Test.assertEqualMessage(storage.findTrackIndexByRefId("pl_sel", "ref_abc_0"), 0, "findTrackIndexByRefId should match tr_tr_id_0 at index 0");

        for (var j = 25; j < 41; j++) {
            storage.upsertSyncedTrack({
                "id" => "tr_id_" + j,
                "serverId" => "srv_" + j,
                "name" => "Track " + j,
                "albumName" => "Alb",
                "artistName" => "Art",
                "durationSeconds" => 200,
                "downloadSize" => 2048,
                "playlistId" => "pl_sel"
            });
        }
        Test.assertEqualMessage(storage.getSyncedTrackCount(), 41, "Appending 16 tracks should reach 41 synced tracks");
        Test.assertEqualMessage(Application.Storage.getValue("st_n") as Number, 3, "41 tracks must span 3 chunks");

        // 3. Chunked pending tracks (25 tracks: 1 existing updated, 1 oversized skipped, 1 duplicate skipped, 1 failed skipped)
        storage.initPendingSyncTracks();
        Test.assertEqualMessage(storage.hasPendingSyncTracks(), false, "Empty pending store should report false");
        Application.Storage.setValue("tr_tr_id_1", "ref_drop_removed");
        Application.Storage.setValue("tr_tr_id_new_fail", "ref_drop_fail");
        var pendingBatch = [];
        // Existing kept track tr_id_0 with updated title
        pendingBatch.add({
            "id" => "tr_id_0",
            "serverId" => "srv_0",
            "name" => "Track 0 Server Canonical",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 180,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        // Brand new track to download (valid)
        pendingBatch.add({
            "id" => "tr_id_new_ok",
            "serverId" => "srv_new_ok",
            "name" => "New Track OK",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 210,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        // Duplicate of tr_id_new_ok
        pendingBatch.add({
            "id" => "tr_id_new_ok",
            "serverId" => "srv_new_ok",
            "name" => "New Track OK",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 210,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        // Oversized new track (exceeds 52428800)
        pendingBatch.add({
            "id" => "tr_id_oversized",
            "serverId" => "srv_oversized",
            "name" => "Huge Track",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 3600,
            "downloadSize" => 60000000,
            "playlistId" => "pl_sel"
        });
        // Add remaining existing tracks tr_id_2..tr_id_19 plus tr_id_new_fail -> total 23 pending items (2 chunks)
        for (var k = 2; k <= 19; k++) {
            pendingBatch.add({
                "id" => "tr_id_" + k,
                "serverId" => "srv_" + k,
                "name" => "Track " + k,
                "albumName" => "Alb",
                "artistName" => "Art",
                "durationSeconds" => 180,
                "downloadSize" => 1024,
                "playlistId" => "pl_sel"
            });
        }
        pendingBatch.add({
            "id" => "tr_id_new_fail",
            "serverId" => "srv_new_fail",
            "name" => "Track Fail",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 180,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        storage.appendPendingSyncTracks(pendingBatch);

        Test.assertEqualMessage(storage.hasPendingSyncTracks(), true, "Populated pending store should report true");
        Test.assertEqualMessage(storage.getPendingSyncChunkCount(), 2, "23 pending tracks must span 2 chunks");
        Test.assertEqualMessage(storage.loadPendingSyncChunk(0).size(), 20, "First pending chunk should have 20 items");
        Test.assertEqualMessage(storage.loadPendingSyncChunk(1).size(), 3, "Second pending chunk should have 3 items");

        var localIds = storage.loadSyncedTrackIds();
        // Pre-existing tr_id_new_fail in local synced list to verify failed removal below as well
        storage.upsertSyncedTrack({
            "id" => "tr_id_new_fail",
            "serverId" => "srv_new_fail",
            "name" => "Track Fail",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 180,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });
        // Count should include tr_id_new_ok and tr_id_new_fail (2), skipping duplicate, oversized, and already-local tracks
        Test.assertEqualMessage(storage.countPendingTracksToDownload(localIds, 52428800), 2, "countPendingTracksToDownload must skip local, duplicate, and oversized tracks");

        // Simulate successful download of tr_id_new_ok before finalize reconcile
        storage.upsertSyncedTrack({
            "id" => "tr_id_new_ok",
            "serverId" => "srv_new_ok",
            "name" => "New Track OK",
            "albumName" => "Alb",
            "artistName" => "Art",
            "durationSeconds" => 210,
            "downloadSize" => 1024,
            "playlistId" => "pl_sel"
        });

        // 4. Reconcile pl_sel: keeps tr_id_0 (updated name) + tr_id_2..19 + tr_id_new_ok (20), drops tr_id_1 + tr_id_25..40 + failed tr_id_new_fail, keeps pl_unsel (5)
        storage.reconcileSyncedTracksFromPending(["pl_sel"], {"tr_id_new_fail" => true});
        var countsAfter = storage.getSyncedTrackCountsByPlaylist();
        Test.assertEqualMessage(countsAfter["pl_unsel"] as Number, 5, "Unselected playlist pl_unsel tracks must remain intact");
        Test.assertEqualMessage(countsAfter["pl_sel"] as Number, 20, "Selected playlist pl_sel should have 20 kept tracks after reconcile");
        Test.assertMessage(Application.Storage.getValue("tr_tr_id_1") == null, "Removed track tr_ key must be deleted");
        Test.assertMessage(Application.Storage.getValue("tr_tr_id_new_fail") == null, "Failed track tr_ key must be deleted");
        var checkPage0 = storage.loadSyncedTrackPageForPlaylist("pl_sel", 0, 5);
        Test.assertEqualMessage(((checkPage0["tracks"] as Array)[0] as JellyfinTrack).name, "Track 0 Server Canonical", "Reconcile should apply canonical pending metadata");

        // 5. Verify SyncFlowController cancel bumps library revision so partial sync playlists show up immediately
        var revBeforeCancel = getApp().getLibraryRevision();
        var syncCtrl = new SyncFlowController();
        syncCtrl.cancelBackgroundDownload();
        Test.assertMessage(getApp().getLibraryRevision() > revBeforeCancel, "cancelBackgroundDownload should bump library revision");
        storage.clearCancelRequested();

        // Full cleanup
        Application.Storage.deleteValue("tr_tr_id_0");
        Application.Storage.deleteValue("tr_tr_id_1");
        Application.Storage.deleteValue("tr_tr_id_new_fail");
        Application.Storage.deleteValue("cached_playlists");
        Application.Storage.deleteValue("sync_state");
        storage.clearSyncedTracks();
        storage.clearPendingSyncTracks();
        return true;
    }

    // Tier 2: Test QR pairing session ID generation uses valid alphabet and high entropy
    (:test)
    static function testGenerateSessionIdRandomness(logger as Test.Logger) as Boolean {
        var flow = new SettingsWizardFlow();
        var allowed = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
        var seen = {};
        for (var i = 0; i < 100; i++) {
            var id = flow.generateSessionId();
            Test.assertEqualMessage(id.length(), 6, "Session ID must be 6 characters");
            for (var j = 0; j < id.length(); j++) {
                var ch = id.substring(j, j + 1);
                Test.assertMessage(allowed.find(ch) != null, "Session ID char must be alphanumeric uppercase");
            }
            seen[id] = true;
        }
        // Old timer-based generator could only produce ~36 distinct values.
        Test.assertMessage(seen.size() > 36, "100 generated session IDs should have > 36 distinct values");
        return true;
    }
}
