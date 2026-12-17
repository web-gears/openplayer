import Toybox.Application;
import Toybox.Lang;
import Toybox.Media;
import ScaleHelper;

(:background)
class StorageManager {
    private static const TRACK_DELIM = "|";
    private static const RECORD_DELIM = "\n";
    private static const MAX_PLAYLISTS_FREE = 1;
    private static const IS_PAID = true;
    private static const TRACK_CHUNK_SIZE = 20;
    private static const SYNCED_PREFIX = "st_";
    private static const SYNCED_COUNT_KEY = "st_n";
    private static const SYNCED_LEGACY_KEY = "synced_tracks_str";
    private static const PENDING_PREFIX = "pt_";
    private static const PENDING_COUNT_KEY = "pt_n";
    private static const PENDING_LEGACY_KEY = "pending_sync_tracks_str";

    function initialize() {}

    function canSelectPlaylist(currentCount as Number) as Boolean {
        if (IS_PAID) {
            return true;
        }
        return currentCount < MAX_PLAYLISTS_FREE;
    }

    function getMaxPlaylists() as Number {
        if (IS_PAID) {
            return 999;
        }
        return MAX_PLAYLISTS_FREE;
    }

    function isConfigured() as Boolean {
        var server = getServer();
        if (server.length() == 0) { return false; }
        var token = getAuthToken();
        if (token != null && token.length() > 0) { return true; }
        var username = getUsername();
        var password = getPassword();
        return username.length() > 0 && password.length() > 0;
    }

    function getPreferredBitrate(durationSeconds as Number?) as Number {
        var bitrateSetting = 0;
        try {
            var pref = Application.Properties.getValue("audio_bitrate") as Number?;
            if (pref != null) {
                bitrateSetting = pref;
            }
        } catch (e) {
        }
        if (bitrateSetting == 128) {
            return 128000;
        } else if (bitrateSetting == 192) {
            return 192000;
        } else if (bitrateSetting == 256) {
            return 256000;
        } else if (bitrateSetting == 320) {
            return 320000;
        }
        // Auto mode (0 or unset): 128k for tracks > 20 mins, else 256k
        if (durationSeconds != null && durationSeconds > 1200) {
            return 128000;
        }
        return 256000;
    }

    function setServer(url as String?) as Void {
        if (url == null) {
            return;
        }
        var cleanUrl = url;
        var prefix = "";
        if (
            cleanUrl.length() > 7 &&
            cleanUrl.substring(0, 7).equals("http://")
        ) {
            prefix = "http://";
            cleanUrl = cleanUrl.substring(7, cleanUrl.length());
        } else if (
            cleanUrl.length() > 8 &&
            cleanUrl.substring(0, 8).equals("https://")
        ) {
            prefix = "https://";
            cleanUrl = cleanUrl.substring(8, cleanUrl.length());
        }
        while (cleanUrl.length() > 0 && cleanUrl.substring(cleanUrl.length() - 1, cleanUrl.length()).equals("/")) {
            cleanUrl = cleanUrl.substring(0, cleanUrl.length() - 1);
        }
        Storage.setValue("jellyfin_server", prefix + cleanUrl);
    }

    function getServer() as String {
        var propsUrl = Application.Properties.getValue("jellyfin_server") as String?;
        if (propsUrl != null && propsUrl.length() > 0) {
            return propsUrl;
        }
        var url = Storage.getValue("jellyfin_server") as String?;
        return url == null ? "" : url;
    }

    function getUsername() as String {
        var props = Application.Properties.getValue("jellyfin_username") as String?;
        if (props != null && props.length() > 0) {
            return props;
        }
        var stored = Storage.getValue("jellyfin_username") as String?;
        return stored != null ? stored : "";
    }

    function getPassword() as String {
        var props = Application.Properties.getValue("jellyfin_password") as String?;
        if (props != null && props.length() > 0) {
            return props;
        }
        var stored = Storage.getValue("jellyfin_password") as String?;
        return stored != null ? deobfuscate(stored) : "";
    }

    function setAuthToken(token as String?) as Void {
        if (token == null) {
            return;
        }
        Storage.setValue("jellyfin_token", token);
    }

    function getAuthToken() as String? {
        return Storage.getValue("jellyfin_token") as String?;
    }

    function setUserId(userId as String?) as Void {
        if (userId == null) {
            return;
        }
        Storage.setValue("jellyfin_userId", userId);
    }

    function getUserId() as String? {
        return Storage.getValue("jellyfin_userId") as String?;
    }

    function saveSyncState(state as SyncState) as Void {
        var ids = state.selectedPlaylistIds;
        var idsStr = "";
        for (var i = 0; i < ids.size(); i++) {
            if (i > 0) { idsStr = idsStr + TRACK_DELIM; }
            idsStr = idsStr + ids[i];
        }
        var encoded = idsStr + RECORD_DELIM +
            state.lastSyncTimestamp.toString() + RECORD_DELIM +
            state.totalSizeBytes.toString();
        Storage.setValue("sync_state", encoded);
    }

    function savePlaylists(playlists as Array<JellyfinPlaylist>) as Void {
        var parts = [];
        for (var i = 0; i < playlists.size(); i++) {
            var p = playlists[i];
            parts.add(
                p.id + TRACK_DELIM + sanitizeField(p.name) + TRACK_DELIM + p.trackCount.toString()
            );
        }
        var encoded = "";
        for (var i = 0; i < parts.size(); i++) {
            if (i > 0) { encoded = encoded + RECORD_DELIM; }
            encoded = encoded + parts[i];
        }
        Storage.setValue("cached_playlists", encoded);
    }

    function loadPlaylists() as Array<JellyfinPlaylist> {
        var result = [];
        var raw = Storage.getValue("cached_playlists");

        if (raw instanceof Array) {
            var data = raw as Array;
            for (var i = 0; i < data.size(); i++) {
                var item = data[i];
                if (item instanceof JellyfinPlaylist) {
                    result.add(item);
                } else if (item instanceof Dictionary) {
                    var dict = item as Dictionary;
                    var id = dict["Id"] != null ? dict["Id"] as String? : (dict["id"] != null ? dict["id"] as String? : null);
                    var name = dict["Name"] != null ? dict["Name"] as String? : (dict["name"] != null ? dict["name"] as String? : null);
                    var count = dict["trackCount"] as Number?;
                    if (id != null && name != null) {
                        result.add(
                            new JellyfinPlaylist(
                                id,
                                name,
                                count != null ? count : 0
                            )
                        );
                    }
                }
            }
        } else if (raw instanceof String) {
            var encoded = raw as String;
            if (encoded.length() > 0) {
                var records = ScaleHelper.splitString(encoded, RECORD_DELIM);
                for (var i = 0; i < records.size(); i++) {
                    var rec = records[i];
                    if (rec == null || rec.length() == 0) { continue; }
                    var fields = ScaleHelper.splitString(rec, TRACK_DELIM);
                    if (fields.size() >= 2) {
                        var pId = fields[0];
                        var pCount = 0;
                        var pName = "";
                        if (fields.size() == 2) {
                            pName = fields[1];
                        } else if (fields.size() == 3) {
                            pName = fields[1];
                            var cnt = fields[2].toNumber();
                            pCount = cnt != null ? cnt : 0;
                        } else {
                            var cnt = fields[fields.size() - 1].toNumber();
                            pCount = cnt != null ? cnt : 0;
                            for (var f = 1; f < fields.size() - 1; f++) {
                                if (f > 1) { pName = pName + " "; }
                                pName = pName + fields[f];
                            }
                        }
                        if (pId != null && pId.length() > 0) {
                            result.add(new JellyfinPlaylist(pId, pName, pCount));
                        }
                    }
                }
            }
        }

        return result;
    }

    function loadSyncState() as SyncState {
        var state = new SyncState();
        var raw = Storage.getValue("sync_state");

        if (raw instanceof Dictionary) {
            var data = raw as Dictionary;
            var size = data["totalSizeBytes"] as Number?;
            if (size != null) {
                state.totalSizeBytes = size;
            }
            var selected = data["selected_playlists"] as Array?;
            if (selected != null) {
                state.selectedPlaylistIds = selected;
            }
        } else if (raw instanceof String) {
            var encoded = raw as String;
            if (encoded.length() > 0) {
                var records = ScaleHelper.splitString(encoded, RECORD_DELIM);
                if (records.size() >= 3) {
                    var idsStr = records[0];
                    if (idsStr.length() > 0) {
                        var idParts = ScaleHelper.splitString(idsStr, TRACK_DELIM);
                        for (var i = 0; i < idParts.size(); i++) {
                            state.selectedPlaylistIds.add(idParts[i]);
                        }
                    }
                    var ts = records[1].toNumber();
                    if (ts != null) { state.lastSyncTimestamp = ts; }
                    var sz = records[2].toNumber();
                    if (sz != null) { state.totalSizeBytes = sz; }
                }
            }
        }

        return state;
    }

    function savePlaybackPlaylistSelection(idx as Number) as Void {
        Storage.setValue("playback_playlist_selection", idx);
    }

    function getPlaybackPlaylistSelection() as Number {
        var idx = Storage.getValue("playback_playlist_selection") as Number?;
        return idx != null ? idx : 0;
    }

    function savePlaybackTrackSelection(idx as Number) as Void {
        Storage.setValue("playback_track_selection", idx);
    }

    function getPlaybackTrackSelection() as Number {
        var idx = Storage.getValue("playback_track_selection") as Number?;
        return idx != null ? idx : 0;
    }

    function savePlaybackMode(mode as String) as Void {
        Storage.setValue("playback_mode", mode);
    }

    function getPlaybackMode() as String {
        var mode = Storage.getValue("playback_mode") as String?;
        return mode != null ? mode : "music";
    }

    function savePlaybackPosition(idx as Number) as Void {
        Storage.setValue("playback_position", idx);
    }

    function getPlaybackPosition() as Number {
        var idx = Storage.getValue("playback_position") as Number?;
        return idx != null ? idx : 0;
    }

    function saveActivePlaylistId(id as String) as Void {
        Storage.setValue("active_playlist_id", id);
    }

    function getActivePlaylistId() as String? {
        return Storage.getValue("active_playlist_id") as String?;
    }

    function saveShuffle(on as Boolean) as Void {
        Storage.setValue("playback_shuffle", on);
    }

    function getShuffle() as Boolean {
        var val = Storage.getValue("playback_shuffle") as Boolean?;
        return val != null ? val : false;
    }

    function saveRepeatMode(mode as Number) as Void {
        Storage.setValue("playback_repeat_mode", mode);
    }

    function getRepeatMode() as Number? {
        return Storage.getValue("playback_repeat_mode") as Number?;
    }

    function clearDownloads() as Void {
        purgeAllCachedAudio();

        Storage.deleteValue("sync_state");
        clearSyncedTracks();
        Storage.deleteValue("sync_error_msg");
        Storage.deleteValue("sync_loading");
        Storage.deleteValue("current_playlist_index");
        Storage.deleteValue("current_track_index");
        Storage.deleteValue("playback_position");
        Storage.deleteValue("playback_playlist_selection");
        Storage.deleteValue("playback_track_selection");
        Storage.deleteValue("options_selection");
        Storage.deleteValue("options_track_selection");
        Storage.deleteValue("pending_remove_playlist_id");
        Storage.deleteValue("multi_session_queue");
        Storage.deleteValue("default_playlist_id");
        Storage.deleteValue("active_playlist_id");
        Storage.deleteValue("pending_playlist_id");
    }

    function purgeAllCachedAudio() as Void {
        var refs = [];
        var iter = Media.getContentRefIter({:contentType => Media.CONTENT_TYPE_AUDIO});
        if (iter != null) {
            var ref = iter.next();
            while (ref != null) {
                refs.add(ref);
                ref = iter.next();
            }
        }
        for (var i = 0; i < refs.size(); i++) {
            Media.deleteCachedItem(refs[i] as Media.ContentRef);
        }
    }

    function deleteCachedItemByTitle(title as String) as Void {
        var refs = [];
        var iter = Media.getContentRefIter({:contentType => Media.CONTENT_TYPE_AUDIO});
        if (iter != null) {
            var ref = iter.next();
            while (ref != null) {
                refs.add(ref);
                ref = iter.next();
            }
        }
        for (var i = 0; i < refs.size(); i++) {
            var contentRef = refs[i] as Media.ContentRef;
            var content = Media.getCachedContentObj(contentRef) as Media.Content?;
            if (content != null) {
                var meta = content.getMetadata();
                if (meta.title != null && meta.title.equals(title)) {
                    Media.deleteCachedItem(contentRef);
                    return;
                }
            }
        }
    }

    private function sanitizeField(str as String?) as String {
        if (str == null) { return ""; }
        if (str.find("|") == null && str.find("\n") == null && str.find("\r") == null) {
            return str;
        }
        var res = "";
        for (var i = 0; i < str.length(); i++) {
            var ch = str.substring(i, i + 1);
            if (ch.equals("|") || ch.equals("\n") || ch.equals("\r")) {
                res = res + " ";
            } else {
                res = res + ch;
            }
        }
        return res;
    }

    private function clearExistingChunks(prefix as String, countKey as String) as Void {
        var oldCount = Storage.getValue(countKey) as Number?;
        if (oldCount != null && oldCount > 0) {
            for (var i = 0; i < oldCount; i++) {
                Storage.deleteValue(prefix + i.toString());
            }
        }
        Storage.deleteValue(countKey);
    }

    private function clearChunkedStore(prefix as String, countKey as String, legacyKey as String) as Void {
        clearExistingChunks(prefix, countKey);
        Storage.deleteValue(legacyKey);
    }

    function clearSyncedTracks() as Void {
        clearChunkedStore(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        Storage.deleteValue("synced_tracks");
    }

    private function joinLines(lines as Array<String>) as String {
        var res = "";
        for (var i = 0; i < lines.size(); i++) {
            if (i > 0) {
                res = res + RECORD_DELIM;
            }
            res = res + lines[i];
        }
        return res;
    }

    private function splitChunkLines(chunkRaw as String?) as Array<String> {
        var result = [] as Array<String>;
        if (chunkRaw == null || chunkRaw.length() == 0) {
            return result;
        }
        var parts = ScaleHelper.splitString(chunkRaw, RECORD_DELIM);
        for (var i = 0; i < parts.size(); i++) {
            var rec = parts[i] as String?;
            if (rec != null && rec.length() > 0) {
                result.add(rec);
            }
        }
        return result;
    }

    private function ensureMigrated(prefix as String, countKey as String, legacyKey as String) as Number {
        var legacy = Storage.getValue(legacyKey);
        if (legacy != null) {
            clearExistingChunks(prefix, countKey);
            var chunkIdx = 0;
            if (legacy instanceof String) {
                var rem = legacy as String;
                var chunkStr = "";
                var inChunk = 0;
                while (rem.length() > 0) {
                    var nl = rem.find(RECORD_DELIM);
                    var line = null;
                    if (nl == null) {
                        line = rem;
                        rem = "";
                    } else {
                        line = rem.substring(0, nl);
                        var nextRem = rem.substring(nl + 1, rem.length());
                        rem = nextRem != null ? nextRem : "";
                    }
                    if (line == null || line.length() == 0) {
                        continue;
                    }
                    if (inChunk > 0) {
                        chunkStr = chunkStr + RECORD_DELIM;
                    }
                    chunkStr = chunkStr + line;
                    inChunk++;
                    if (inChunk >= TRACK_CHUNK_SIZE) {
                        Storage.setValue(prefix + chunkIdx.toString(), chunkStr);
                        chunkIdx++;
                        chunkStr = "";
                        inChunk = 0;
                    }
                }
                if (inChunk > 0) {
                    Storage.setValue(prefix + chunkIdx.toString(), chunkStr);
                    chunkIdx++;
                }
            } else if (legacy instanceof Array) {
                var arr = legacy as Array;
                var chunkStr = "";
                var inChunk = 0;
                for (var i = 0; i < arr.size(); i++) {
                    var item = arr[i];
                    if (item == null) { continue; }
                    var line = encodeTrack(item);
                    if (line.length() == 0) { continue; }
                    if (inChunk > 0) {
                        chunkStr = chunkStr + RECORD_DELIM;
                    }
                    chunkStr = chunkStr + line;
                    inChunk++;
                    if (inChunk >= TRACK_CHUNK_SIZE) {
                        Storage.setValue(prefix + chunkIdx.toString(), chunkStr);
                        chunkIdx++;
                        chunkStr = "";
                        inChunk = 0;
                    }
                }
                if (inChunk > 0) {
                    Storage.setValue(prefix + chunkIdx.toString(), chunkStr);
                    chunkIdx++;
                }
            }
            if (chunkIdx > 0) {
                Storage.setValue(countKey, chunkIdx);
            }
            Storage.deleteValue(legacyKey);
            return chunkIdx;
        }
        var count = Storage.getValue(countKey) as Number?;
        return (count != null && count > 0) ? count : 0;
    }

    private function appendEncodedLines(
        newLines as Array<String>,
        prefix as String,
        countKey as String,
        legacyKey as String
    ) as Void {
        if (newLines.size() == 0) {
            return;
        }
        var count = ensureMigrated(prefix, countKey, legacyKey);
        var buf = [] as Array<String>;
        var writeIdx = count;
        if (count > 0) {
            var lastIdx = count - 1;
            var lastRaw = Storage.getValue(prefix + lastIdx.toString()) as String?;
            var existing = splitChunkLines(lastRaw);
            for (var i = 0; i < existing.size(); i++) {
                buf.add(existing[i]);
            }
            writeIdx = lastIdx;
        }

        for (var j = 0; j < newLines.size(); j++) {
            buf.add(newLines[j]);
        }

        var pos = 0;
        var chunkBuf = [] as Array<String>;
        while (pos < buf.size()) {
            chunkBuf.add(buf[pos]);
            pos++;
            if (chunkBuf.size() >= TRACK_CHUNK_SIZE || pos == buf.size()) {
                Storage.setValue(prefix + writeIdx.toString(), joinLines(chunkBuf));
                writeIdx++;
                chunkBuf = [] as Array<String>;
            }
        }
        if (writeIdx > count) {
            Storage.setValue(countKey, writeIdx);
        }
    }

    private function parseTrackFields(rec as String) as Array? {
        if (rec.length() == 0) {
            return null;
        }
        var fields = ScaleHelper.splitString(rec, TRACK_DELIM);
        var fc = fields.size();
        if (fc < 6) {
            return null;
        }
        var idStr = fields[0] as String?;
        var trackServerId = fields[1] as String?;
        var trackName = fields[2] as String?;
        var trackAlbum = "Unknown Album";
        var trackArtist = "Unknown Artist";
        var trackDuration = 0;
        var trackSize = 0;
        var trackPlaylistId = "";

        if (fc == 8) {
            trackAlbum = fields[3] as String;
            trackArtist = fields[4] as String;
            var dur = (fields[5] as String).toNumber();
            trackDuration = dur != null ? dur : 0;
            var sz = (fields[6] as String).toNumber();
            trackSize = sz != null ? sz : 0;
            trackPlaylistId = fields[7] as String;
        } else if (fc > 8) {
            var dur = (fields[fc - 3] as String).toNumber();
            trackDuration = dur != null ? dur : 0;
            var sz = (fields[fc - 2] as String).toNumber();
            trackSize = sz != null ? sz : 0;
            trackPlaylistId = fields[fc - 1] as String;
            trackAlbum = fields[fc - 5] as String;
            trackArtist = fields[fc - 4] as String;
            var rebuiltName = "";
            for (var f = 2; f <= fc - 6; f++) {
                if (f > 2) { rebuiltName = rebuiltName + " "; }
                rebuiltName = rebuiltName + (fields[f] as String);
            }
            trackName = rebuiltName;
        } else if (fc == 7) {
            trackAlbum = fields[3] as String;
            trackArtist = fields[4] as String;
            var dur = (fields[5] as String).toNumber();
            trackDuration = dur != null ? dur : 0;
            var sz = (fields[6] as String).toNumber();
            trackSize = sz != null ? sz : 0;
        } else if (fc == 6) {
            trackAlbum = fields[3] as String;
            trackArtist = fields[4] as String;
            var dur = (fields[5] as String).toNumber();
            trackDuration = dur != null ? dur : 0;
        }

        if (trackServerId == null || trackServerId.length() == 0 ||
            trackName == null || trackName.length() == 0) {
            return null;
        }
        return [
            idStr != null ? idStr : trackServerId,
            trackServerId,
            trackName,
            trackAlbum.length() > 0 ? trackAlbum : "Unknown Album",
            trackArtist.length() > 0 ? trackArtist : "Unknown Artist",
            trackDuration,
            trackSize,
            trackPlaylistId
        ];
    }

    private function parseTrackRecord(rec as String) as JellyfinTrack? {
        var f = parseTrackFields(rec);
        if (f == null) {
            return null;
        }
        return new JellyfinTrack(
            f[0],
            f[1] as String,
            f[2] as String,
            f[3] as String,
            f[4] as String,
            f[5] as Number,
            f[6] as Number,
            f[7] as String
        );
    }

    private function parseTrackRecordDict(rec as String) as Dictionary? {
        var f = parseTrackFields(rec);
        if (f == null) {
            return null;
        }
        return {
            "id" => f[0],
            "serverId" => f[1],
            "name" => f[2],
            "albumName" => f[3],
            "artistName" => f[4],
            "durationSeconds" => f[5],
            "downloadSize" => f[6],
            "playlistId" => f[7]
        };
    }

    private function extractTrackIdentity(rec as String) as Array? {
        if (rec.length() == 0) {
            return null;
        }
        var fields = ScaleHelper.splitString(rec, TRACK_DELIM);
        var fc = fields.size();
        if (fc < 6) {
            return null;
        }
        var sid = fields[1] as String?;
        if (sid == null || sid.length() == 0) {
            return null;
        }
        var hasName = false;
        if (fc <= 8) {
            var n = fields[2] as String?;
            hasName = (n != null && n.length() > 0);
        } else {
            for (var f = 2; f <= fc - 6; f++) {
                var part = fields[f] as String?;
                if (part != null && part.length() > 0) {
                    hasName = true;
                    break;
                }
            }
        }
        if (!hasName) {
            return null;
        }
        var idStr = fields[0] as String?;
        var resolvedId = idStr != null ? idStr : sid;
        var pid = "";
        var szVal = 0;
        if (fc >= 8) {
            var szParsed = (fields[fc - 2] as String).toNumber();
            szVal = szParsed != null ? szParsed : 0;
            pid = fields[fc - 1] as String;
        } else if (fc == 7) {
            var szParsed = (fields[6] as String).toNumber();
            szVal = szParsed != null ? szParsed : 0;
        }
        return [resolvedId, sid, pid, szVal];
    }

    function saveSyncedTracks(tracks as Array) as Void {
        var oldCount = Storage.getValue(SYNCED_COUNT_KEY) as Number?;
        var chunkIdx = 0;
        var chunkStr = "";
        var inChunk = 0;
        for (var i = 0; i < tracks.size(); i++) {
            var t = tracks[i];
            if (t == null) { continue; }
            var line = encodeTrack(t);
            if (line.length() == 0) { continue; }
            if (inChunk > 0) {
                chunkStr = chunkStr + RECORD_DELIM;
            }
            chunkStr = chunkStr + line;
            inChunk++;
            if (inChunk >= TRACK_CHUNK_SIZE) {
                Storage.setValue(SYNCED_PREFIX + chunkIdx.toString(), chunkStr);
                chunkIdx++;
                chunkStr = "";
                inChunk = 0;
            }
        }
        if (inChunk > 0) {
            Storage.setValue(SYNCED_PREFIX + chunkIdx.toString(), chunkStr);
            chunkIdx++;
        }
        if (oldCount != null && oldCount > chunkIdx) {
            for (var d = chunkIdx; d < oldCount; d++) {
                Storage.deleteValue(SYNCED_PREFIX + d.toString());
            }
        }
        if (chunkIdx > 0) {
            Storage.setValue(SYNCED_COUNT_KEY, chunkIdx);
        } else {
            Storage.deleteValue(SYNCED_COUNT_KEY);
        }
        Storage.deleteValue(SYNCED_LEGACY_KEY);
    }

    function loadSyncedTracks() as Array {
        var tracks = [];
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var parsed = parseTrackRecord(lines[i]);
                if (parsed != null) {
                    tracks.add(parsed);
                }
            }
        }
        return tracks;
    }

    function upsertSyncedTrack(track as Dictionary) as Void {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var trackId = track["id"] != null ? track["id"].toString() : "";
        if (trackId.length() > 0) {
            for (var c = 0; c < count; c++) {
                var key = SYNCED_PREFIX + c.toString();
                var raw = Storage.getValue(key) as String?;
                if (raw == null || raw.find(trackId + TRACK_DELIM) == null) {
                    continue;
                }
                var lines = splitChunkLines(raw);
                for (var i = 0; i < lines.size(); i++) {
                    var ident = extractTrackIdentity(lines[i]);
                    if (ident != null && (ident[0] as String).equals(trackId)) {
                        var existing = parseTrackRecord(lines[i]);
                        if (existing != null) {
                            var pid = track["playlistId"] as String?;
                            if (pid != null && pid.length() > 0) {
                                existing.playlistId = pid;
                            }
                            var name = track["name"] as String?;
                            if (name != null) { existing.name = name; }
                            var album = track["albumName"] as String?;
                            if (album != null) { existing.albumName = album; }
                            var artist = track["artistName"] as String?;
                            if (artist != null) { existing.artistName = artist; }
                            lines[i] = encodeTrack(existing);
                            Storage.setValue(key, joinLines(lines));
                            return;
                        }
                    }
                }
            }
        }
        appendEncodedLines([encodeTrack(track)], SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
    }

    function getSyncedTrackCount() as Number {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var total = 0;
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                if (extractTrackIdentity(lines[i]) != null) {
                    total++;
                }
            }
        }
        return total;
    }

    function loadSyncedTrackIds() as Dictionary {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var ids = {};
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident != null) {
                    var tid = ident[0] as String;
                    if (tid.length() > 0) {
                        ids[tid] = true;
                    }
                }
            }
        }
        return ids;
    }

    function getSyncedTrackCountsByPlaylist() as Dictionary {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var counts = {};
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident != null) {
                    var pid = ident[2] as String;
                    if (pid.length() > 0) {
                        var cur = counts[pid] as Number?;
                        counts[pid] = cur != null ? (cur + 1) : 1;
                    }
                }
            }
        }
        return counts;
    }

    function getSyncedTrackCountForPlaylist(playlistId as String?) as Number {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var total = 0;
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                var tPid = ident[2] as String;
                if (playlistId == null || tPid.equals(playlistId)) {
                    total++;
                }
            }
        }
        return total;
    }

    function loadSyncedTracksForPlaylist(playlistId as String?) as Array {
        if (playlistId == null) {
            return loadSyncedTracks();
        }
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var tracks = [];
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident != null && (ident[2] as String).equals(playlistId)) {
                    var parsed = parseTrackRecord(lines[i]);
                    if (parsed != null) {
                        tracks.add(parsed);
                    }
                }
            }
        }
        return tracks;
    }

    function loadSyncedTrackPageForPlaylist(playlistId as String?, pageStart as Number, pageSize as Number) as Dictionary {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var total = 0;
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                if (playlistId == null || (ident[2] as String).equals(playlistId)) {
                    total++;
                }
            }
        }

        var clampedStart = pageStart;
        if (clampedStart >= total && total > 0 && pageSize > 0) {
            clampedStart = ((total - 1) / pageSize) * pageSize;
        }
        if (clampedStart < 0) {
            clampedStart = 0;
        }

        var pageEnd = clampedStart + pageSize;
        var pageTracks = [];
        if (pageSize > 0 && clampedStart < total) {
            var matchIdx = 0;
            for (var c = 0; c < count; c++) {
                if (matchIdx >= pageEnd) {
                    break;
                }
                var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
                for (var i = 0; i < lines.size(); i++) {
                    var ident = extractTrackIdentity(lines[i]);
                    if (ident == null) { continue; }
                    if (playlistId != null && !(ident[2] as String).equals(playlistId)) {
                        continue;
                    }
                    if (matchIdx >= clampedStart && matchIdx < pageEnd) {
                        var parsed = parseTrackRecord(lines[i]);
                        if (parsed != null) {
                            pageTracks.add(parsed);
                        }
                    }
                    matchIdx++;
                    if (matchIdx >= pageEnd) {
                        break;
                    }
                }
            }
        }

        return {
            "tracks" => pageTracks,
            "total" => total,
            "pageStart" => clampedStart
        };
    }

    function scanSyncedPlaylistSummary() as Dictionary {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var uniqueIds = [];
        var seenIds = {};
        var countsById = {};
        var totalTracks = 0;
        var orphanCount = 0;

        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                totalTracks++;
                var pid = ident[2] as String;
                if (pid.length() > 0 && !pid.equals("0")) {
                    if (seenIds[pid] == null) {
                        seenIds[pid] = true;
                        uniqueIds.add(pid);
                    }
                    var cur = countsById[pid] as Number?;
                    countsById[pid] = cur != null ? (cur + 1) : 1;
                } else {
                    orphanCount++;
                }
            }
        }

        return {
            "uniqueIds" => uniqueIds,
            "countsById" => countsById,
            "totalTracks" => totalTracks,
            "orphanCount" => orphanCount
        };
    }

    function healOrphanPlaylistIds(fallbackId as String) as Boolean {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var anyChanged = false;
        for (var c = 0; c < count; c++) {
            var key = SYNCED_PREFIX + c.toString();
            var lines = splitChunkLines(Storage.getValue(key) as String?);
            var chunkChanged = false;
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                var pid = ident[2] as String;
                if (pid.length() == 0 || pid.equals("0")) {
                    var jt = parseTrackRecord(lines[i]);
                    if (jt != null) {
                        jt.playlistId = fallbackId;
                        lines[i] = encodeTrack(jt);
                        chunkChanged = true;
                        anyChanged = true;
                    }
                }
            }
            if (chunkChanged) {
                Storage.setValue(key, joinLines(lines));
            }
        }
        return anyChanged;
    }

    function findTrackIndexByRefId(playlistId as String?, refIdStr as String) as Number {
        var count = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var filteredIdx = 0;
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                var tPid = ident[2] as String;
                if (playlistId != null && !tPid.equals(playlistId)) {
                    continue;
                }
                var tid = ident[0] as String;
                if (tid.length() > 0) {
                    var storedRef = Storage.getValue("tr_" + tid) as String?;
                    if (storedRef != null && storedRef.equals(refIdStr)) {
                        return filteredIdx;
                    }
                }
                filteredIdx++;
            }
        }
        return -1;
    }

    private function reconcileSyncedChunksWithMap(pendingLineById as Dictionary, selectedPlaylistIds as Array) as Void {
        if (pendingLineById.keys().size() == 0) {
            return;
        }
        var selected = {};
        for (var i = 0; i < selectedPlaylistIds.size(); i++) {
            var pid = selectedPlaylistIds[i];
            if (pid != null) {
                selected[pid.toString()] = true;
            }
        }

        var oldCount = ensureMigrated(SYNCED_PREFIX, SYNCED_COUNT_KEY, SYNCED_LEGACY_KEY);
        var outBuf = [] as Array<String>;
        var outChunkIdx = 0;
        var removedIds = [];
        var keptIds = {};

        for (var c = 0; c < oldCount; c++) {
            var lines = splitChunkLines(Storage.getValue(SYNCED_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var line = lines[i];
                var ident = extractTrackIdentity(line);
                if (ident == null) { continue; }
                var tid = ident[0] as String;
                var sid = ident[1] as String;
                var tPid = ident[2] as String;

                var pLine = (tid.length() > 0 ? pendingLineById[tid] : null) as String?;
                if (pLine == null && sid.length() > 0) {
                    pLine = pendingLineById[sid] as String?;
                }

                if (pLine != null) {
                    outBuf.add(pLine);
                    markKeptIds(keptIds, tid, sid);
                    var pIdent = extractTrackIdentity(pLine);
                    if (pIdent != null) {
                        markKeptIds(keptIds, pIdent[0] as String, pIdent[1] as String);
                    }
                } else if (tPid.length() > 0 && selected[tPid] != null) {
                    if (tid.length() > 0) {
                        removedIds.add(tid);
                    }
                    if (sid.length() > 0 && !sid.equals(tid)) {
                        removedIds.add(sid);
                    }
                } else {
                    outBuf.add(line);
                    markKeptIds(keptIds, tid, sid);
                }

                if (outBuf.size() >= TRACK_CHUNK_SIZE) {
                    Storage.setValue(SYNCED_PREFIX + outChunkIdx.toString(), joinLines(outBuf));
                    outChunkIdx++;
                    outBuf = [] as Array<String>;
                }
            }
        }

        if (outBuf.size() > 0) {
            Storage.setValue(SYNCED_PREFIX + outChunkIdx.toString(), joinLines(outBuf));
            outChunkIdx++;
        }
        for (var d = outChunkIdx; d < oldCount; d++) {
            Storage.deleteValue(SYNCED_PREFIX + d.toString());
        }
        if (outChunkIdx > 0) {
            Storage.setValue(SYNCED_COUNT_KEY, outChunkIdx);
        } else {
            Storage.deleteValue(SYNCED_COUNT_KEY);
        }
        Storage.deleteValue(SYNCED_LEGACY_KEY);

        releaseRemovedTracks(removedIds, keptIds);
    }

    private function markKeptIds(keptIds as Dictionary, tid as String, sid as String) as Void {
        if (tid.length() > 0) { keptIds[tid] = true; }
        if (sid.length() > 0) { keptIds[sid] = true; }
    }

    // Drops the tr_<id> -> ContentRef mapping of tracks removed by a sync and
    // deletes their cached audio, unless a kept track still uses the same id or
    // the same cached file. Without this the audio stays in the media cache,
    // unreachable, until "Clear Downloads".
    private function releaseRemovedTracks(removedIds as Array, keptIds as Dictionary) as Void {
        if (removedIds.size() == 0) {
            return;
        }

        var keptRefIds = {};
        var kept = keptIds.keys();
        for (var i = 0; i < kept.size(); i++) {
            var refId = Storage.getValue("tr_" + kept[i].toString()) as String?;
            if (refId != null) {
                keptRefIds[refId] = true;
            }
        }

        var refIdsToDelete = {};
        for (var i = 0; i < removedIds.size(); i++) {
            var id = removedIds[i] as String;
            if (keptIds[id] != null) { continue; }
            var refId = Storage.getValue("tr_" + id) as String?;
            Storage.deleteValue("tr_" + id);
            if (refId != null && keptRefIds[refId] == null) {
                refIdsToDelete[refId] = true;
            }
        }

        if (refIdsToDelete.size() > 0) {
            deleteCachedItemsByRefIds(refIdsToDelete);
        }
    }

    private function deleteCachedItemsByRefIds(refIds as Dictionary) as Void {
        var refs = [];
        var iter = Media.getContentRefIter({:contentType => Media.CONTENT_TYPE_AUDIO});
        if (iter != null) {
            var ref = iter.next();
            while (ref != null) {
                var refId = ref.getId();
                if (refId != null && refIds[refId.toString()] != null) {
                    refs.add(ref);
                }
                ref = iter.next();
            }
        }
        for (var i = 0; i < refs.size(); i++) {
            Media.deleteCachedItem(refs[i] as Media.ContentRef);
        }
    }

    function reconcileSyncedTracksFromPending(selectedPlaylistIds as Array, failedTrackIds as Dictionary?) as Void {
        var ptCount = ensureMigrated(PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
        if (ptCount == 0) {
            return;
        }
        var pendingLineById = {};
        for (var c = 0; c < ptCount; c++) {
            var lines = splitChunkLines(Storage.getValue(PENDING_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var line = lines[i];
                var ident = extractTrackIdentity(line);
                if (ident == null) { continue; }
                var tid = ident[0] as String;
                var sid = ident[1] as String;
                if (failedTrackIds != null) {
                    if ((tid.length() > 0 && failedTrackIds[tid] != null) ||
                        (sid.length() > 0 && failedTrackIds[sid] != null)) {
                        continue;
                    }
                }
                if (tid.length() > 0) {
                    pendingLineById[tid] = line;
                }
                if (sid.length() > 0 && !sid.equals(tid)) {
                    pendingLineById[sid] = line;
                }
            }
        }
        reconcileSyncedChunksWithMap(pendingLineById, selectedPlaylistIds);
    }

    function reconcileSyncedTracks(pendingTracks as Array, selectedPlaylistIds as Array) as Void {
        if (pendingTracks.size() == 0) {
            return;
        }
        var pendingLineById = {};
        for (var i = 0; i < pendingTracks.size(); i++) {
            var pt = pendingTracks[i] as Dictionary?;
            if (pt == null) { continue; }
            var line = encodeTrack(pt);
            if (line.length() == 0) { continue; }
            var tid = pt["id"] != null ? pt["id"].toString() : "";
            var sid = pt["serverId"] != null ? pt["serverId"].toString() : "";
            if (tid.length() > 0) {
                pendingLineById[tid] = line;
            }
            if (sid.length() > 0 && !sid.equals(tid)) {
                pendingLineById[sid] = line;
            }
        }
        reconcileSyncedChunksWithMap(pendingLineById, selectedPlaylistIds);
    }

    private function obfuscate(str as String) as String {
        var result = "";
        for (var i = 0; i < str.length(); i++) {
            result = result + str.substring(str.length() - 1 - i, str.length() - i);
        }
        return result;
    }

    private function deobfuscate(str as String) as String {
        return obfuscate(str);
    }

    function savePendingPlaylistIds(ids as String) as Void {
        Storage.setValue("pending_playlist_ids", ids);
    }

    function savePendingPlaylistNames(names as String) as Void {
        Storage.setValue("pending_playlist_names", names);
    }

    function savePendingPlaylistResponseCode(code as Number) as Void {
        Storage.setValue("pending_response_code", code);
    }

    function getPendingPlaylistIds() as String? {
        return Storage.getValue("pending_playlist_ids") as String?;
    }

    function getPendingPlaylistNames() as String? {
        return Storage.getValue("pending_playlist_names") as String?;
    }

    function getPendingPlaylistResponseCode() as Number {
        var code = Storage.getValue("pending_response_code") as Number;
        return code != null ? code : -1;
    }

    function getPendingSyncChunkCount() as Number {
        return ensureMigrated(PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
    }

    function hasPendingSyncTracks() as Boolean {
        var count = getPendingSyncChunkCount();
        for (var c = 0; c < count; c++) {
            var raw = Storage.getValue(PENDING_PREFIX + c.toString()) as String?;
            if (raw != null && raw.length() > 0) {
                return true;
            }
        }
        return false;
    }

    function loadPendingSyncChunk(chunkIdx as Number) as Array {
        var tracks = [];
        var lines = splitChunkLines(Storage.getValue(PENDING_PREFIX + chunkIdx.toString()) as String?);
        for (var i = 0; i < lines.size(); i++) {
            var dict = parseTrackRecordDict(lines[i]);
            if (dict != null) {
                tracks.add(dict);
            }
        }
        return tracks;
    }

    function loadPendingSyncTracks() as Array {
        var tracks = [];
        var count = ensureMigrated(PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(PENDING_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var dict = parseTrackRecordDict(lines[i]);
                if (dict != null) {
                    tracks.add(dict);
                }
            }
        }
        return tracks;
    }

    function countPendingTracksToDownload(localIds as Dictionary, maxSizeBytes as Number) as Number {
        var count = ensureMigrated(PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
        var toDownload = 0;
        var counted = {};
        for (var c = 0; c < count; c++) {
            var lines = splitChunkLines(Storage.getValue(PENDING_PREFIX + c.toString()) as String?);
            for (var i = 0; i < lines.size(); i++) {
                var ident = extractTrackIdentity(lines[i]);
                if (ident == null) { continue; }
                var tid = ident[0] as String;
                if (tid.length() > 0 && (localIds[tid] != null || counted[tid] != null)) {
                    continue;
                }
                var sz = ident[3] as Number;
                if (sz > maxSizeBytes) {
                    continue;
                }
                if (tid.length() > 0) {
                    counted[tid] = true;
                }
                toDownload++;
            }
        }
        return toDownload;
    }

    function clearPendingSyncTracks() as Void {
        clearChunkedStore(PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
    }

    function initPendingSyncTracks() as Void {
        clearPendingSyncTracks();
    }

    function appendPendingSyncTracks(tracks as Array) as Void {
        var lines = [] as Array<String>;
        for (var i = 0; i < tracks.size(); i++) {
            var t = tracks[i];
            if (t == null) { continue; }
            var encoded = encodeTrack(t);
            if (encoded.length() > 0) {
                lines.add(encoded);
            }
        }
        appendEncodedLines(lines, PENDING_PREFIX, PENDING_COUNT_KEY, PENDING_LEGACY_KEY);
    }

    private function encodeTrack(t) as String {
        var id = "";
        var serverId = "";
        var name = "";
        var albumName = "";
        var artistName = "";
        var durationSeconds = 0;
        var downloadSize = 0;
        var playlistId = "";

        if (t instanceof Dictionary) {
            var dict = t as Dictionary;
            var idVal = dict["id"];
            id = idVal != null ? idVal.toString() : "";
            var sVal = dict["serverId"];
            serverId = sVal != null ? sVal.toString() : "";
            var nVal = dict["name"];
            name = nVal != null ? nVal.toString() : "";
            var alVal = dict["albumName"];
            albumName = alVal != null ? alVal.toString() : "";
            var arVal = dict["artistName"];
            artistName = arVal != null ? arVal.toString() : "";
            var durVal = dict["durationSeconds"];
            if (durVal instanceof Number) {
                durationSeconds = durVal as Number;
            } else if (durVal != null) {
                var parsedDur = durVal.toString().toNumber();
                durationSeconds = parsedDur != null ? parsedDur : 0;
            }
            var szVal = dict["downloadSize"];
            if (szVal instanceof Number) {
                downloadSize = szVal as Number;
            } else if (szVal != null) {
                var parsedSz = szVal.toString().toNumber();
                downloadSize = parsedSz != null ? parsedSz : 0;
            }
            var pVal = dict["playlistId"];
            playlistId = pVal != null ? pVal.toString() : "";
        } else if (t instanceof JellyfinTrack) {
            var jt = t as JellyfinTrack;
            id = jt.id != null ? jt.id.toString() : "";
            serverId = jt.serverId != null ? jt.serverId : "";
            name = jt.name != null ? jt.name : "";
            albumName = jt.albumName != null ? jt.albumName : "";
            artistName = jt.artistName != null ? jt.artistName : "";
            durationSeconds = jt.durationSeconds != null ? jt.durationSeconds : 0;
            downloadSize = jt.downloadSize != null ? jt.downloadSize : 0;
            playlistId = jt.playlistId != null ? jt.playlistId : "";
        }

        return id +
            TRACK_DELIM + serverId +
            TRACK_DELIM + sanitizeField(name) +
            TRACK_DELIM + sanitizeField(albumName) +
            TRACK_DELIM + sanitizeField(artistName) +
            TRACK_DELIM + durationSeconds.toString() +
            TRACK_DELIM + downloadSize.toString() +
            TRACK_DELIM + playlistId;
    }

    function saveSyncProgressDict(dict as Dictionary) as Void {
        Storage.setValue("sync_progress", dict);
    }

    function loadSyncProgressDict() as Dictionary? {
        return Storage.getValue("sync_progress") as Dictionary?;
    }

    function clearSyncProgress() as Void {
        Storage.deleteValue("sync_progress");
    }

    function saveCancelRequested(val as Boolean) as Void {
        Storage.setValue("sync_cancel", val);
    }

    function isCancelRequested() as Boolean {
        var val = Storage.getValue("sync_cancel") as Boolean?;
        return val != null ? val : false;
    }

    function clearCancelRequested() as Void {
        Storage.deleteValue("sync_cancel");
    }
}
