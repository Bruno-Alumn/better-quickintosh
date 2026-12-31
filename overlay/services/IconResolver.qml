pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    reloadableId: "iconResolver"

    readonly property var imageExtensions: ({
        png: true, jpg: true, jpeg: true, jfif: true, gif: true, bmp: true,
        webp: true, avif: true, heic: true, heif: true, tiff: true, tif: true,
        ico: true, svg: true, svgz: true, psd: true, xcf: true, kra: true, ora: true
    })

    function extensionOf(name) {
        return name.indexOf(".") > 0 ? name.split(".").pop().toLowerCase() : ""
    }

    function isImageFile(name) {
        return root.imageExtensions[root.extensionOf(name)] === true
    }

    function fileIconName(name) {
        var ext = root.extensionOf(name)
        if (ext === "pdf") return "application-pdf"
        if (root.imageExtensions[ext] === true) return "image-x-generic"
        if (ext === "mp4" || ext === "mkv") return "video-x-generic"
        if (ext === "mp3" || ext === "flac") return "audio-x-generic"
        return "text-x-generic"
    }

    function retheme(path) {
        if (!path)
            return path
        return path.replace(/\/MacTahoe(-dark|-light)?\//, "/" + Theme.iconTheme + "/")
    }

    property var iconCache: ({})
    Connections { target: Theme; function onIconThemeChanged() { root.iconCache = ({}) } }
    Connections { target: DesktopEntries.applications; function onValuesChanged() { root.iconCache = ({}) } }
    function byName(name) {
        const wallpaperIcon=WallpaperFiles.resolve(name)
        if(wallpaperIcon)return wallpaperIcon
        if (!name) return ""
        if (name.charAt(0) === "/" || name.indexOf("file://") === 0 || name.indexOf("image://") === 0) return root.resolve(name)
        var key = Theme.iconTheme + ":" + name
        if (root.iconCache[key] !== undefined) return LayeredIcons.resolve(root.iconCache[key],name)
        var value = root.retheme(Quickshell.iconPath(name, true))
        root.iconCache[key] = value
        return LayeredIcons.resolve(value,name)
    }

    function forApp(entry) {
        return entry ? LayeredIcons.resolve(entry.icon ? root.byName(entry.icon) : "", entry.desktopId || entry.id || entry.name, true) : ""
    }

    function forAppId(appId) {
        return appId ? root.forApp(DesktopEntries.heuristicLookup(appId)) : ""
    }

    function forFile(name) {
        const mimeIcon = root.fileIconName(name)
        return root.byName(mimeIcon) || "file://" + Quickshell.shellDir + "/assets/icons_desktop/MacTahoe/mimes/scalable/" + mimeIcon + ".svg"
    }

    function forFolder() {
        var path = root.byName("folder")
        return path !== "" ? path : root.byName("inode-directory")
    }

    function generic() {
        var names = ["application-x-executable", "application-x-executable-symbolic", "unknown"]
        for (var i = 0; i < names.length; i++) {
            var path = root.byName(names[i])
            if (path !== "") return path
        }
        // Not "image-missing": without it in the theme, that is a pink checkerboard.
        return "file://" + Quickshell.shellDir + "/assets/icons/settings-png/launchpad.png"
    }

    function resolve(source) {
        const wallpaperIcon=WallpaperFiles.forSource(source)
        if(wallpaperIcon)return wallpaperIcon
        if (!source) return ""
        if (source.indexOf("file://") === 0 || source.indexOf("image://") === 0) return LayeredIcons.resolve(root.retheme(source),source)
        if (source.charAt(0) === "/") return LayeredIcons.resolve(root.retheme("file://" + source),source)
        return root.byName(source)
    }
}
