.pragma library

// Modular, app-agnostic notification action router.
// Dynamically resolves how clicking any notification should act:
//   1. Native Freedesktop D-Bus action ("default" or primary open/view action)
//   2. Local file / screenshot / media path (hints, image-path, file://, or body path)
//   3. Deep-link / HTTP(S) URL in hints or body
//   4. Fuzzy live-window match (appId + title context) -> focus, restore, & raise
//   5. DesktopEntry launch fallback

var IMAGE_EXTS = {
    png: true, jpg: true, jpeg: true, webp: true,
    gif: true, bmp: true, svg: true, avif: true, tif: true, tiff: true
};

var MEDIA_PREVIEW_EXTS = {
    png: true, jpg: true, jpeg: true, webp: true,
    gif: true, bmp: true, svg: true, avif: true,
    mp4: true, mkv: true, webm: true, mov: true, pdf: true
};

var ICON_PATH_PREFIXES = [
    "/usr/share/icons/",
    "/usr/share/pixmaps/",
    "/nix/store/",
    "/var/lib/flatpak/exports/share/icons/"
];

function _isThemeIconPath(p) {
    if (!p) return true;
    for (var i = 0; i < ICON_PATH_PREFIXES.length; i++) {
        if (p.indexOf(ICON_PATH_PREFIXES[i]) === 0) return true;
    }
    return p.indexOf("/icons/hicolor/") >= 0 || p.indexOf("/assets/icons") >= 0;
}

function _stripPunctuation(s) {
    return String(s || "").replace(/[.,;:!?)'"\]>]+$/, "").replace(/^['"(<[]+/, "");
}

function _normalizeFileCandidate(raw, homeDir) {
    if (!raw) return "";
    var s = _stripPunctuation(String(raw).trim());
    if (s.indexOf("file://") === 0) {
        try { s = decodeURIComponent(s.slice(7)); }
        catch (e) { s = s.slice(7); }
    }
    if (s.indexOf("~/") === 0 && homeDir) {
        s = homeDir + s.slice(1);
    }
    if (s.charAt(0) !== "/") return "";
    if (_isThemeIconPath(s)) return "";
    return s;
}

// A body is simple markup: "Tom &amp; Jerry.mkv". &amp; last, or "&amp;lt;" becomes "<".
function _plain(body) {
    return String(body || "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&(?:apos|#0?39|#x27);/gi, "'").replace(/&amp;/g, "&");
}

function _extOf(path) {
    var base = path.slice(path.lastIndexOf("/") + 1);
    var dot = base.lastIndexOf(".");
    return dot > 0 ? base.slice(dot + 1).toLowerCase() : "";
}

function extractLocalPath(notification, homeDir) {
    if (!notification) return null;
    var hints = notification.hints || {};

    // 1. Explicit Quickintosh / Freedesktop file hints
    var directCandidates = [
        notification.actionPath,
        hints["x-quickintosh-path"],
        hints["x-file-path"],
        hints["image-path"],
        hints["image_path"],
        notification.image
    ];
    for (var i = 0; i < directCandidates.length; i++) {
        var c = _normalizeFileCandidate(directCandidates[i], homeDir);
        if (c) {
            var ext = _extOf(c);
            return { path: c, ext: ext, isImage: !!IMAGE_EXTS[ext], canQuickLook: !!MEDIA_PREVIEW_EXTS[ext] };
        }
    }

    // 2. Scan body & summary for file:// URIs or user paths (/home/..., ~/..., /tmp/..., /run/media/...)
    var text = _plain(notification.body) + "\n" + String(notification.summary || "");
    var uriMatch = text.match(/file:\/\/[^\s"'<>]+/i);
    if (uriMatch) {
        var u = _normalizeFileCandidate(uriMatch[0], homeDir);
        if (u) {
            var uext = _extOf(u);
            return { path: u, ext: uext, isImage: !!IMAGE_EXTS[uext], canQuickLook: !!MEDIA_PREVIEW_EXTS[uext] };
        }
    }

    // Match paths (also tolerate spaces if the whole trimmed line is a single path,
    // but not text after a file name: "/home/me/a.png copied to clipboard")
    var lines = text.split(/\r?\n/);
    for (var j = 0; j < lines.length; j++) {
        var line = lines[j].trim();
        if (/^(~\/|\/home\/|\/tmp\/|\/run\/media\/|\/mnt\/)/.test(line) && line.indexOf("://") < 0
                && !(/^\S*\.[A-Za-z0-9]{1,8}\s/.test(line) && !/\.[A-Za-z0-9]{1,8}$/.test(line))) {
            var lp = _normalizeFileCandidate(line, homeDir);
            if (lp) {
                var lext = _extOf(lp);
                return { path: lp, ext: lext, isImage: !!IMAGE_EXTS[lext], canQuickLook: !!MEDIA_PREVIEW_EXTS[lext] };
            }
        }
    }

    // Only at the start of a word: https://example.com/home/news is not a file.
    var tokenMatch = text.match(/(?:^|[\s"'(<>\[])((?:~\/|\/(?:home|tmp|run\/media|mnt)\/)[^\s"'<>]+)/);
    if (tokenMatch) {
        var tp = _normalizeFileCandidate(tokenMatch[1], homeDir);
        if (tp) {
            var textExt = _extOf(tp);
            return { path: tp, ext: textExt, isImage: !!IMAGE_EXTS[textExt], canQuickLook: !!MEDIA_PREVIEW_EXTS[textExt] };
        }
    }

    return null;
}

function extractUrl(notification) {
    if (!notification) return "";
    var hints = notification.hints || {};
    var direct = notification.actionUrl || hints["x-quickintosh-url"] || hints["url"] || "";
    if (direct && /^https?:\/\//i.test(String(direct))) {
        return _stripPunctuation(direct);
    }
    var text = String(notification.body || "") + " " + String(notification.summary || "");
    var m = text.match(/https?:\/\/[^\s"'<>]+/i);
    if (!m) return "";
    var raw = m[0].replace(/&amp;/g, "&");
    var url = _stripPunctuation(raw);
    // Keep a bracket that closes one inside the address: /wiki/Foo_(bar)
    if (raw.charAt(url.length) === ")" && url.split("(").length > url.split(")").length) url += ")";
    return url;
}

function findPrimaryAction(notification) {
    if (!notification || !notification.actions) return null;
    var acts = notification.actions;
    for (var i = 0; i < acts.length; i++) {
        if (acts[i] && acts[i].identifier === "default") return acts[i];
    }
    for (var j = 0; j < acts.length; j++) {
        var a = acts[j];
        if (!a) continue;
        var id = String(a.identifier || "").toLowerCase();
        var lbl = String(a.text || "").toLowerCase();
        if (/^(open|view|show|activate|focus)$/.test(id) || /^(open|view|show)$/.test(lbl)) {
            return a;
        }
    }
    return null;
}

function _norm(v) {
    return String(v || "").toLowerCase().replace(/\.desktop$/, "").trim();
}

function _lastSegment(v) {
    var s = _norm(v);
    var dot = s.lastIndexOf(".");
    return dot >= 0 ? s.slice(dot + 1) : s;
}

function scoreWindowMatch(win, identities, summary, body) {
    if (!win) return 0;
    var appId = _norm(win.appId);
    var appSeg = _lastSegment(appId);
    var title = _norm(win.title);
    var score = 0;

    for (var i = 0; i < identities.length; i++) {
        var id = _norm(identities[i]);
        if (!id) continue;
        var idSeg = _lastSegment(id);
        if (appId === id) {
            score = Math.max(score, 100);
        } else if (appSeg && idSeg && appSeg === idSeg) {
            score = Math.max(score, 85);
        } else if (appId && id.length >= 3 && (appId.indexOf(id) >= 0 || id.indexOf(appId) >= 0)) {
            score = Math.max(score, 70);
        } else if (title && id.length >= 3 && title.indexOf(id) >= 0) {
            score = Math.max(score, 40);
        }
    }

    if (score > 0 && title) {
        // Context bonus: if notification summary mentions a channel/tab/doc matching this specific window title
        var sum = _norm(summary);
        if (sum.length >= 4 && title.indexOf(sum) >= 0) score += 25;
        var words = sum.split(/\s+/).filter(function(w) { return w.length >= 4; });
        for (var k = 0; k < Math.min(words.length, 4); k++) {
            if (title.indexOf(words[k]) >= 0) { score += 8; break; }
        }
        if (win.activated) score += 5;
    }

    return score;
}
