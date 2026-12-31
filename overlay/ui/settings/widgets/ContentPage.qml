import qs.settingsapp
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import qs.services
import qs.components

ScrollView {
    id: root

    default property alias content: _col.data
    property string pageTitle: ""
    property var sectionItems:[]
    function rebuildSections(){sectionItems=_col.children.filter(item=>item!==sectionIndex && item.visible && typeof item.title==='string' && item.title.length>0)}
    function jumpToSection(item){root.contentItem.contentY=Math.max(0,Math.min(root.contentHeight-root.availableHeight,item.y+_col.y-8))}
    onVisibleChanged:if(visible)sectionRebuild.restart()
    onContentHeightChanged:sectionRebuild.restart()
    Timer{id:sectionRebuild;interval:40;onTriggered:root.rebuildSections()}

    clip: true
    contentHeight: _col.y + _col.implicitHeight + 24
    background: Item {}
    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

    ScrollBar.vertical: SettingsScrollBar{parent:root;x:root.width-width;y:0;height:root.height;z:20}

    ColumnLayout {
        id: _col
        width: Math.min(760,root.width - 48)
        x: (root.width-width)/2
        y: 16
        spacing: 18
        onChildrenChanged:sectionRebuild.restart()
        RowLayout{
            id:sectionIndex;Layout.fillWidth:true;visible:root.sectionItems.length>3
            Item{Layout.fillWidth:true}
            TahoeCombo{model:root.sectionItems.map(item=>I18n.tr(item.title));currentIndex:-1;displayText:I18n.tr('Jump to…');onActivated:index=>root.jumpToSection(root.sectionItems[index])}
        }
    }
}
