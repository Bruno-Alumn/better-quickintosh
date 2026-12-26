import QtQuick
import QtQuick.Controls.Basic
import QtTest

// Tab and the keys on what is otherwise only clicked. Run by run.sh with qmltestrunner, next to copies of the two files.
Item {
    id: page
    width: 300
    height: 200

    KeyTarget { id: first; name: "Wi-Fi"; toggles: true; on: true; onActivated: presses.push("first"); onMenuRequested: presses.push("menu") }
    KeyTarget { id: off; enabled: false }
    KeyTarget { id: last; name: "Capture"; onActivated: presses.push("last") }
    property var presses: []

    TestCase {
        name: "KeyTarget"
        when: windowShown
        function init() { page.presses = []; first.forceActiveFocus() }

        function test_tab_passes_over_what_is_off() {
            keyClick(Qt.Key_Tab)
            verify(last.activeFocus)
        }
        function test_keys_press_it() {
            keyClick(Qt.Key_Space); keyClick(Qt.Key_Return); keyClick(Qt.Key_Enter); keyClick(Qt.Key_A)
            keyClick(Qt.Key_Menu); keyClick(Qt.Key_F10, Qt.ShiftModifier); keyClick(Qt.Key_F10)
            compare(page.presses, ["first", "first", "first", "menu", "menu"])
        }
        function test_a_hidden_one_is_not_pressed() {
            page.presses = []
            first.visible = false
            keyClick(Qt.Key_Space)
            first.visible = true
            keyClick(Qt.Key_Space)
            compare(page.presses, [])
        }
        function test_what_a_screen_reader_hears() {
            compare([first.Accessible.name, first.Accessible.role, first.Accessible.checked], ["Wi-Fi", Accessible.CheckBox, true])
            compare([last.Accessible.role, last.Accessible.checkable], [Accessible.Button, false])
        }
    }

    TestCase {
        name: "NotificationCard"
        when: windowShown
        property Item card

        // The real card needs the whole shell: only its rule for showing the buttons is taken from it.
        function initTestCase() {
            const request = new XMLHttpRequest()
            request.open("GET", Qt.resolvedUrl("NotifItem.qml"), false)
            request.send()
            const rule = request.responseText.match(/readonly property bool keyboardInside:\{[\s\S]*?\n \}/)
            verify(rule, "no rule in NotifItem.qml")
            card = Qt.createQmlObject(`import QtQuick; import QtQuick.Controls.Basic
                Item { id: root; width: 300; height: 60
                    ${rule[0]}
                    property alias key: cardKey; property alias open: open; property alias close: close
                    KeyTarget { id: cardKey }
                    Button { id: open; visible: root.keyboardInside }
                    Button { id: close; x: 100; enabled: root.keyboardInside } }`, page, Qt.resolvedUrl("card.qml"))
        }
        function test_tab_goes_through_its_buttons() {
            last.forceActiveFocus()
            verify(!card.keyboardInside && !card.open.visible)
            for (const item of [card.key, card.open, card.close]) {
                keyClick(Qt.Key_Tab)
                verify(item.activeFocus, String(item))
                verify(card.keyboardInside && card.open.visible && card.close.enabled)
            }
            keyClick(Qt.Key_Tab)
            verify(!card.keyboardInside)
        }
        function test_a_clicked_button_does_not_hold_them() {
            card.key.forceActiveFocus()
            mouseClick(card.open)
            tryVerify(() => !card.keyboardInside)
        }
    }
}
