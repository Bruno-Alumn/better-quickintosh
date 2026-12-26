import QtQuick
import qs.services

Loader {
    id: slot

    Rectangle{anchors.fill:parent;z:-1;visible:slot.path!=="" && slot.imageStatus===Image.Ready;color:ShellConfig.options.wallpaper.backgroundColor}
    property string path: ""
    property size targetSize: Qt.size(0, 0)
    readonly property int imageStatus: item ? item.status : Image.Null
    signal ready()

    // Without a size the whole picture would be read, for a glass that has no place yet.
    sourceComponent: path === "" || targetSize.width < 2 ? null : (path.indexOf("itemgrabber") === 0 ? grabImage : fileImage)
    onImageStatusChanged: if (imageStatus === Image.Ready) ready()

    Component {
        id: fileImage
        Image {
            source: GlassWallpaper.sourceUrl(slot.path)
            sourceSize: slot.targetSize
            fillMode: ShellConfig.options.wallpaper.fit==='fit' ? Image.PreserveAspectFit:ShellConfig.options.wallpaper.fit==='stretch' ? Image.Stretch:ShellConfig.options.wallpaper.fit==='center' ? Image.Pad:Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            onStatusChanged: if (status === Image.Ready) slot.ready()
        }
    }

    Component {
        id: grabImage
        Image {
            source: GlassWallpaper.sourceUrl(slot.path)
            fillMode: ShellConfig.options.wallpaper.fit==='fit' ? Image.PreserveAspectFit:ShellConfig.options.wallpaper.fit==='stretch' ? Image.Stretch:ShellConfig.options.wallpaper.fit==='center' ? Image.Pad:Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            onStatusChanged: if (status === Image.Ready) slot.ready()
        }
    }
}
