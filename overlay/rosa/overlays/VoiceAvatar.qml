import qs.services as RenderPolicy
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import qs.rosa.services
Item {
    id: root
    property string image: ""
    property string name: ""
    property bool speaking: false
    property bool indicator: false
    property bool ringInside: false
    // Render the alpha edge above display resolution, including fractional DPI.
    readonly property real rasterScale: Math.max(2, Screen.devicePixelRatio * 2)
    Rectangle {
        id: portrait
        anchors.centerIn:parent; width:Math.min(root.width,root.height); height:width
        radius:width/2; color:photo.status===Image.Ready ? "transparent":"#5865f2"; antialiasing:true
        Text { anchors.centerIn:parent; visible:photo.status!==Image.Ready; text:(Array.from(root.name)[0] || '').toUpperCase(); color:"white"; font.pixelSize:Math.round(parent.width*0.46); textFormat:Text.PlainText }
        Image {
            id:photo
            anchors.fill:parent; source:IslandConfig.s("voiceAvatars") ? root.image : ""
            sourceSize:Qt.size(256,256); fillMode:Image.PreserveAspectCrop
            asynchronous:true; cache:true; smooth:true; mipmap:true
            layer.enabled:status===Image.Ready && width>0 && height>0
            layer.textureSize:Qt.size(Math.ceil(width*root.rasterScale),Math.ceil(height*root.rasterScale))
            layer.smooth:true
            layer.effect:MultiEffect {
                maskEnabled:true; maskSource:maskTexture
                // Keep fractional alpha at the circle's edge. The defaults
                // threshold it away, defeating the high-resolution mask.
                maskThresholdMin:0.5; maskSpreadAtMin:1.0
            }
        }
        Rectangle {
            id:mask; anchors.fill:parent; radius:width/2; color:"white"
            antialiasing:true
        }
        ShaderEffectSource {
            id:maskTexture; sourceItem:mask; hideSource:true; visible:false
            live:true; smooth:true
            textureSize:Qt.size(Math.ceil(portrait.width*root.rasterScale),Math.ceil(portrait.height*root.rasterScale))
        }
    }
    Rectangle {
        id:ring
        anchors.fill:portrait; anchors.margins:root.ringInside ? 0:-2; radius:width/2; color:"transparent"; antialiasing:true
        SequentialAnimation on opacity {
 paused:running && !RenderPolicy.RenderingState.ambientAnimations

            running:root.speaking && root.visible && IslandConfig.s("voicePulse")
            loops:Animation.Infinite
            NumberAnimation { to:0.55; duration:650 }
            NumberAnimation { to:1; duration:650 }
            onRunningChanged:if(!running) ring.opacity=1
        }
        border.pixelAligned:false
        border.width:root.speaking && IslandConfig.s("voiceAura") ? (width<=20 ? 1.5:2) : 0; border.color:"#23a55a"
    }
    Rectangle {
        visible:root.indicator; width:Math.max(6,root.width*0.24); height:width; radius:width/2
        anchors.right:portrait.right; anchors.bottom:portrait.bottom; antialiasing:true
        color:root.speaking ? "#23a55a" : "#747f8d"; border.width:1; border.color:"#14151c"
    }
}
