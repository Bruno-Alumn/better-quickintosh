import QtQuick
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.services
TahoeButton { settingsAction:true;
 id: root
 property string value: ''
 property bool recording: false
 property string pendingChord: ''
 property bool bare: false
 highlighted: recording
 signal recorded(string chord)
 text: recording ? I18n.tr(bare ? 'Add ⌘, ⌥ or ⌃' : 'Press a shortcut…') : value
 implicitWidth: 190
 Accessible.name: recording ? I18n.tr('Press a shortcut…') : value
 onClicked: { pendingChord = ''; bare = false; recording = !recording; if (recording) forceActiveFocus() }
 onActiveFocusChanged: if (!activeFocus) recording = false
 ShortcutInhibitor {
  id: inhibitor
  window: root.QsWindow.window
  enabled: root.recording
  onCancelled: root.recording = false
 }
 Timer { interval: 15000; running: root.recording; onTriggered: root.recording = false }
 Keys.onShortcutOverride: event => { if (root.recording) event.accepted = true }
 Keys.onPressed: event => {
  if (!root.recording) return
  event.accepted = true
  if (event.isAutoRepeat) return
  if (event.key === Qt.Key_Escape) { root.recording = false; return }
  if ([Qt.Key_Control, Qt.Key_Shift, Qt.Key_Alt, Qt.Key_Meta, Qt.Key_AltGr].includes(event.key)) return
  if (!inhibitor.active) return
  const names = ({[Qt.Key_Print]:'Print',[Qt.Key_CapsLock]:'Caps_Lock',[Qt.Key_ScrollLock]:'Scroll_Lock',[Qt.Key_NumLock]:'Num_Lock',[Qt.Key_Pause]:'Pause',[Qt.Key_Menu]:'Menu',[Qt.Key_MonBrightnessUp]:'XF86MonBrightnessUp',[Qt.Key_MonBrightnessDown]:'XF86MonBrightnessDown',[Qt.Key_VolumeUp]:'XF86AudioRaiseVolume',[Qt.Key_VolumeDown]:'XF86AudioLowerVolume',[Qt.Key_VolumeMute]:'XF86AudioMute',[Qt.Key_MediaPlay]:'XF86AudioPlay',[Qt.Key_MediaTogglePlayPause]:'XF86AudioPlay',[Qt.Key_MediaPause]:'XF86AudioPause',[Qt.Key_MediaStop]:'XF86AudioStop',[Qt.Key_MediaNext]:'XF86AudioNext',[Qt.Key_MediaPrevious]:'XF86AudioPrev',[Qt.Key_Asterisk]:'asterisk',[Qt.Key_Space]:'space',[Qt.Key_Return]:'Return',[Qt.Key_Enter]:'KP_Enter',[Qt.Key_Tab]:'Tab',[Qt.Key_Backtab]:'Tab',[Qt.Key_Backspace]:'BackSpace',[Qt.Key_Delete]:'Delete',[Qt.Key_Insert]:'Insert',[Qt.Key_Home]:'Home',[Qt.Key_End]:'End',[Qt.Key_PageUp]:'Prior',[Qt.Key_PageDown]:'Next',[Qt.Key_Left]:'Left',[Qt.Key_Right]:'Right',[Qt.Key_Up]:'Up',[Qt.Key_Down]:'Down',[Qt.Key_Plus]:'plus',[Qt.Key_Minus]:'minus',[Qt.Key_Equal]:'equal',[Qt.Key_Slash]:'slash',[Qt.Key_Backslash]:'backslash',[Qt.Key_Comma]:'comma',[Qt.Key_Period]:'period',[Qt.Key_Semicolon]:'semicolon',[Qt.Key_Apostrophe]:'apostrophe',[Qt.Key_BracketLeft]:'bracketleft',[Qt.Key_BracketRight]:'bracketright',[Qt.Key_QuoteLeft]:'grave'})
  // Shift with 8 is "*" here and "(" there: a number by its place.
  const place = event.nativeScanCode
  const digit = place >= 10 && place <= 19 ? String((place - 9) % 10) : ''
  let key = (event.modifiers & Qt.ShiftModifier) && digit || names[event.key] || ''
  if (event.key >= Qt.Key_F1 && event.key <= Qt.Key_F35) key = 'F' + (event.key - Qt.Key_F1 + 1)
  else if ((event.key >= 0x30 && event.key <= 0x39) || (event.key >= 0x41 && event.key <= 0x5a)) key = String.fromCharCode(event.key)
  // ñ has no name here, nor é on a French 2: by their place then.
  if (!key) key = digit
  if (!key && place > 8 && place < 256) key = 'code:' + place
  if (!key) return
  // A letter alone would no longer be typed anywhere.
  root.bare = !(event.modifiers & (Qt.MetaModifier | Qt.ControlModifier | Qt.AltModifier)) && !/^(F\d+|XF86.*|Print|Pause|Menu|Scroll_Lock|Num_Lock|Caps_Lock)$/.test(key)
  if (root.bare) return
  if (event.modifiers & Qt.KeypadModifier) {if (/^[0-9]$/.test(key))key='KP_'+key;else key=({plus:'KP_Add',minus:'KP_Subtract',slash:'KP_Divide',asterisk:'KP_Multiply',period:'KP_Decimal'})[key] || key}
  const parts = []
  if (event.modifiers & Qt.MetaModifier) parts.push('Super')
  if (event.modifiers & Qt.ControlModifier) parts.push('Ctrl')
  if (event.modifiers & Qt.AltModifier) parts.push('Alt')
  if (event.modifiers & Qt.ShiftModifier) parts.push('Shift')
  parts.push(key)
  root.pendingChord = parts.join('+')
  // Keep inhibition through key release so this chord cannot launch its old action.
 }
 Keys.onReleased: event => {
  if (!root.recording) return
  event.accepted = true
  if (![Qt.Key_Control, Qt.Key_Shift, Qt.Key_Alt, Qt.Key_Meta, Qt.Key_AltGr].includes(event.key) && root.pendingChord) { const chord=root.pendingChord;root.pendingChord='';root.recording=false;root.recorded(chord) }
 }
}
