import QtQuick
import qs.services
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
Item {
 id:root
 objectName:'shelf-developer-tools'
 property string result:''
 property string error:''
 readonly property var catalog:[
  ['json',I18n.tr('Format JSON')],
  ['minify',I18n.tr('Minify JSON')],
  ['base64',I18n.tr('Encode Base64')],
  ['unbase64',I18n.tr('Decode Base64')],
  ['url',I18n.tr('Encode URL')],
  ['unurl',I18n.tr('Decode URL')],
  ['jwt',I18n.tr('Inspect JWT')],
  ['uuid',I18n.tr('Generate UUID')],
  ['sha256',I18n.tr('SHA-256')],
  ['sha512',I18n.tr('SHA-512')],
  ['html',I18n.tr('Escape HTML')],
  ['unhtml',I18n.tr('Unescape HTML')],
  ['hex',I18n.tr('Encode hex')],
  ['unhex',I18n.tr('Decode hex')],
  ['lines',I18n.tr('Sort lines')],
  ['unique',I18n.tr('Unique lines')],
  ['count',I18n.tr('Count text')],
  ['timestamp',I18n.tr('Unix timestamp')],
  ['qr',I18n.tr('Generate QR code')],
  ['base32',I18n.tr('Encode Base32')],
  ['unbase32',I18n.tr('Decode Base32')],
  ['base64url',I18n.tr('Encode Base64URL')],
  ['unbase64url',I18n.tr('Decode Base64URL')],
  ['jsonstring',I18n.tr('Quote JSON string')],
  ['unjsonstring',I18n.tr('Unquote JSON string')],
  ['sortjson',I18n.tr('Sort JSON keys')],
  ['sha3_256',I18n.tr('SHA3-256')],
  ['sha3_512',I18n.tr('SHA3-512')],
  ['blake2b',I18n.tr('BLAKE2b')],
  ['blake2s',I18n.tr('BLAKE2s')],
  ['sha384',I18n.tr('SHA-384')],
  ['sha224',I18n.tr('SHA-224')],
  ['iso',I18n.tr('ISO to Unix time')],
  ['upper',I18n.tr('Uppercase')],
  ['lower',I18n.tr('Lowercase')],
  ['trim',I18n.tr('Trim lines')],
  ['reverse',I18n.tr('Reverse lines')]
 ]
 readonly property var tools:catalog.map(row=>row[1])
 readonly property string operation:catalog[choice.currentIndex]?.[0] || 'json'
 property bool showResult:false
 property bool pending:false
 function run(){
  if(pending)return
  pending=true;error='';result=''
  ShelfState.send({action:'developerTool',operation:operation,text:input.text})
 }
 Connections {
  target:ShelfState
  function onFailed(){root.pending=false}
  function onDeveloperResult(text,error){
   if(!root.pending)return
   root.pending=false;root.result=text;root.error=error;root.showResult=!error
  }
 }
 ColumnLayout {
  anchors.fill:parent;spacing:6
  RowLayout {
   Layout.fillWidth:true;spacing:5
   Repeater {
    model:[['Base64',2],['JSON',0],[I18n.tr('Hash'),8],['QR',18]]
    delegate:ShelfButton {
     required property var modelData
     visible:root.width>=475
     text:modelData[0];selected:choice.currentIndex===modelData[1];enabled:!root.pending
     onClicked:choice.currentIndex=modelData[1]
    }
   }
   ShelfChoice {
    id:choice;objectName:'developer-tools';Layout.fillWidth:true;Layout.minimumWidth:0
    model:root.tools;enabled:!root.pending
    onCurrentIndexChanged:{root.showResult=false;root.result='';root.error=''}
   }
   ShelfButton{text:I18n.tr('Run');selected:true;enabled:!root.pending;onClicked:root.run()}
  }
  RowLayout {
   Layout.fillWidth:true
   ShelfButton{text:I18n.tr('Input');selected:!root.showResult;onClicked:{root.showResult=false;input.forceActiveFocus()}}
   ShelfButton{text:I18n.tr('Result');selected:root.showResult;onClicked:root.showResult=true}
   Item{Layout.fillWidth:true}
   ShelfButton {
    flat:true;icon:'copy';enabled:root.result.length>0 && root.result.length<=1048576
    accessibleLabel:root.operation==='qr' ? I18n.tr('Copy PNG data URL'):I18n.tr('Copy result')
    onClicked:ShelfState.send({action:'copyText',text:root.result})
   }
  }
  ScrollView {
   visible:!root.showResult;clip:true;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth
   ShelfTextArea {
    id:input;objectName:'developer-input';textFormat:TextEdit.PlainText
    placeholderText:I18n.tr('Paste text here. Processing stays on this computer.')
    wrapMode:TextEdit.Wrap;color:'white';font.family:'SF Mono';font.pixelSize:12;selectByMouse:true
    Keys.onPressed:event=>{if(event.key===Qt.Key_Return && event.modifiers&Qt.ControlModifier){root.run();event.accepted=true}}
   }
  }
  ScrollView {
   visible:root.showResult && root.operation!=='qr';clip:true;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:availableWidth
   ShelfTextArea {
    objectName:'developer-result';text:root.result;textFormat:TextEdit.PlainText
    readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;color:'#e5e5eb';font.family:'SF Mono';font.pixelSize:12
   }
  }
  Image {
   visible:root.showResult && root.operation==='qr';Layout.fillWidth:true;Layout.fillHeight:true
   Layout.minimumHeight:0;Layout.minimumWidth:0;fillMode:Image.PreserveAspectFit;smooth:false;cache:false
   source:visible && root.result.startsWith('data:image/png;base64,') ? root.result:''
   Accessible.name:I18n.tr('QR code')
  }
  Text {
   Layout.fillWidth:true;textFormat:Text.PlainText
   text:root.error || (root.operation==='jwt' ? I18n.tr('Decoded only. The signature is not verified.'):
    root.operation==='qr' ? I18n.tr('Up to 105 UTF-8 bytes · Copy as PNG data URL'):
    root.operation==='iso' ? I18n.tr('Missing time zone defaults to UTC'):I18n.tr('Local processing'))
   color:root.error ? '#ff827b':'#9999a3';font.family:ShelfStyle.textFamily;font.pixelSize:11;elide:Text.ElideRight
  }
 }
}
