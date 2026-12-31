import QtQuick
import qs.services
import qs.components
import qs.settingsapp
import qs.ui.settings.widgets
ContentPage {
 id:root
 readonly property var cfg:ShellConfig.options.capture
 function length(seconds){const s=Math.round(seconds),rest=s%60;return s<60 ? s+' s':Math.floor(s/60)+' min'+(rest ? ' '+rest+' s':'')}
 SettingsCard{
  SettingsRow{label:I18n.tr('Save a PNG automatically when copying');kind:'switch';checked:root.cfg.autoSave;onToggled:value=>root.cfg.autoSave=value}
  SettingsPathRow{label:I18n.tr('Save location');path:root.cfg.directory;onEdited:value=>root.cfg.directory=value}
  SettingsRow{label:I18n.tr('File name');kind:'field';fieldWidth:290;value:root.cfg.filenameTemplate;onEdited:value=>root.cfg.filenameTemplate=value}
  SettingsRow{label:I18n.tr('Fullscreen feedback');kind:'choice';choices:['Flash and notification','Flash only','Off'];selection:['notification','flash','off'].indexOf(root.cfg.feedback);onPicked:index=>root.cfg.feedback=['notification','flash','off'][index]}
  SettingsRow{objectName:'screenshot-cursor-toggle';label:I18n.tr('Show cursor in screenshots');kind:'switch';checked:root.cfg.screenshotCursor;onToggled:value=>root.cfg.screenshotCursor=value}
  SettingsRow{label:I18n.tr('Show pixel magnifier');kind:'switch';checked:root.cfg.magnifier;onToggled:value=>root.cfg.magnifier=value;separator:false}
 }
 SettingsCard{title:I18n.tr('Screen Recording')
  SettingsPathRow{label:I18n.tr('Recording location');path:root.cfg.videoDirectory;onEdited:value=>root.cfg.videoDirectory=value}
  SettingsRow{label:I18n.tr('Record system audio');kind:'switch';checked:root.cfg.recordSystemAudio;onToggled:value=>root.cfg.recordSystemAudio=value}
  SettingsRow{label:I18n.tr('Record microphone');kind:'switch';checked:root.cfg.recordMic;onToggled:value=>root.cfg.recordMic=value}
  SettingsRow{label:I18n.tr('Show cursor in recordings');kind:'switch';checked:root.cfg.recordCursor;onToggled:value=>root.cfg.recordCursor=value}
  SettingsRow{label:I18n.tr('Maximum duration');kind:'slider';minimum:3;maximum:3600;step:1;number:root.cfg.recordMaxSeconds;value:root.length(root.cfg.recordMaxSeconds);onCommitted:value=>root.cfg.recordMaxSeconds=Math.round(value);separator:false}
 }
 SettingsCard{title:I18n.tr('Text Recognition')
  SettingsRow{label:I18n.tr('Recognition languages');kind:'field';value:root.cfg.ocrLanguages;onEdited:value=>root.cfg.ocrLanguages=value;separator:false}
 }
}
