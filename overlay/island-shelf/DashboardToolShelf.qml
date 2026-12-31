import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.rosa.services
import qs.ui.topbar.notch.dashboard
Item {
 id:root
 objectName:'shelf-dashboard-tool'
 property string tool:'aiStats'
 property string request:''
 property string lastAction:''
 property string editingLicense:''
 property bool licenseDetails:false
 property bool licenseForm:false
 readonly property bool editingKey:tool==='keys' && !compact && licenseForm
 function licenseSummary(rows){
  const groups=Object.create(null)
  for(const row of rows){
   const code=row.currency || 'USD'
   if(!groups[code])groups[code]={paid:0,retail:0,saved:0,hasPaid:false,hasRetail:false,paired:false}
   const group=groups[code]
   const paid=row.paid ? Math.round(Number(row.paid)*100):null
   const retail=row.retail ? Math.round(Number(row.retail)*100):null
   if(Number.isFinite(paid)){group.hasPaid=true;group.paid+=paid}
   if(Number.isFinite(retail)){group.hasRetail=true;group.retail+=retail}
   if(Number.isFinite(retail) && Number.isFinite(paid)){group.paired=true;group.saved+=retail-paid}
  }
  const currencies=Object.keys(groups).sort()
  function amount(field,flag){
   return currencies.map(code=>groups[code][flag] ? code+' '+(groups[code][field]/100).toFixed(2):'—').join('\n') || '—'
  }
  return [amount('paid','hasPaid'),amount('retail','hasRetail'),amount('saved','paired'),String(rows.length)]
 }
 readonly property var licenseValues:tool==='keys' ? licenseSummary(result.rows || []):[]
 readonly property bool compact:width<450 || height<260
 property bool refreshAfterExit:false
 property var result:({})
 property var configuration:({})
 property string error:''
 readonly property bool salesHidden:tool==='sales' && (result.hideAmounts===true || (result.hideWhileSharing!==false && (MediaCaptureState.detected || []).some(entry=>entry.kind==='screen')))
 function salesRow(row){return salesHidden ? Object.assign({},row,{value:'••••',detail:I18n.tr('Amounts hidden')}):row}
 property bool configuring:false
 property string search:''
 property bool pinnedOnly:false
 property string stateFilter:''
 property string projectFilter:''
 readonly property var projects:tool==='plane' ? Array.from(new Set((result.rows || []).map(row=>row.project).filter(Boolean))).sort():[]
 property var selectedTask:null
 property string selectedScope:'account'
 property int refreshSeconds:0
 readonly property var refreshIntervals:tool==='aiStats' ? [86400,43200,21600,3600,0]:[900,300,60,0]
 readonly property var matchingRows:(result.rows || []).filter(row=>{
  if(tool==='plane'){
   if(compact)return row.pinned
   if((pinnedOnly && !row.pinned) || (projectFilter && row.project!==projectFilter))return false
  }
  if(!search)return true
  const fields=tool==='plane' ? [row.title,row.detail,row.value,row.description,row.id]:tool==='keys' ? [row.title,row.vendor,row.email,row.url,row.notes]:[row.title,row.detail,row.name,row.displaySymbol]
  return fields.join(' ').toLocaleLowerCase().includes(search.trim().toLocaleLowerCase())
 })
 readonly property var shownRows:tool==='plane' && !compact && stateFilter ? matchingRows.filter(row=>row.value===stateFilter):matchingRows
 readonly property var stateCounts:{
  const counts=Object.create(null)
  if(tool==='plane')for(const row of matchingRows)counts[row.value]=(counts[row.value] || 0)+1
  return counts
 }
 property string revealedId:''
 property string revealedValue:''
 readonly property var titles:({keys:I18n.tr('License Keys'),openrouter:I18n.tr('OpenRouter Usage'),aiStats:I18n.tr('Local AI Stats'),plane:I18n.tr('Plane Tasks'),stocks:I18n.tr('Watchlist'),sales:I18n.tr('Sales')})
 function stockChanged(data){result=Object.assign({},result,{alerts:data.alerts || []});ShelfState.reloadMarketMonitoring()}
 function clearSecret(){cryptoSecret.text='';twelveSecret.text='';revealedId='';revealedValue='';secret.text='';expiry.stop()}
 function resetLicenseForm(){licenseForm=false;editingLicense='';licenseName.text='';secret.text='';vendor.text='';purchaseEmail.text='';productUrl.text='';paid.text='';retail.text='';currency.text='USD';licenseNotes.text='';licenseDetails=false}
 function editLicense(row){clearSecret();licenseForm=true;scroll.contentItem.contentY=0;editingLicense=row.id || '';licenseName.text=row.title || '';secret.text='';vendor.text=row.vendor || '';purchaseEmail.text=row.email || '';productUrl.text=row.url || '';paid.text=row.paid || '';retail.text=row.retail || '';currency.text=row.currency || 'USD';licenseNotes.text=row.notes || '';licenseDetails=!!row.id;Qt.callLater(()=>licenseName.forceActiveFocus())}
 function configurationValues(){return Object.assign({},tool==='sales' ? salesOptions.values:tool==='aiStats' ? aiOptions.values:tool==='stocks' ? {symbols:symbols.text,provider:stockProvider.currentIndex ? 'alpha':'yahoo',intraday:stockIntraday.checked,monitor:stockMonitor.checked,ticker:stockTicker.currentIndex>0 ? stockTicker.model[stockTicker.currentIndex]:'',cryptoCredential:cryptoSecret.text,twelveCredential:twelveSecret.text}:{base:base.text,workspace:workspace.text,project:project.text},{refreshSeconds:root.refreshIntervals[refreshChoice.currentIndex],credential:secret.text})}
 function run(action,extra){
  if(job.running)return
  error='';lastAction=action;request=JSON.stringify(Object.assign({action:action,tool:tool,scope:selectedScope},extra || {}));job.running=true
 }
 onToolChanged:{licenseForm=false;search='';pinnedOnly=false;stateFilter='';projectFilter='';selectedTask=null;clearSecret();result=({});configuration=({});configuring=false;error=''}
 // Closing the island hides its window, and this item stays visible in it.
 readonly property bool shown:visible && !!QsWindow.window?.visible
 onShownChanged:if(!shown)clearSecret()
 Component.onCompleted:if(root.tool==='keys')Qt.callLater(()=>root.run('query'));else if(root.tool==='stocks'){if(ShelfState.marketData.rows)root.result=ShelfState.marketData;else Qt.callLater(()=>root.run('query'))}
 Component.onDestruction:clearSecret()
 Connections{target:ShelfState;function onSalesUpdated(data){if(root.tool==='sales' && !job.running && !root.configuring){root.result=data;root.error=''}}function onMarketUpdated(data){if(root.tool==='stocks' && !job.running && !root.configuring){root.result=data;root.error=''}}}
 Connections{target:IslandBus;function onLockedChanged(){if(IslandBus.locked)root.clearSecret()}}
 Timer{interval:Math.max(1,root.refreshSeconds)*1000;repeat:true;running:root.shown && !root.configuring && root.refreshSeconds>0 && !(root.tool==='stocks' && ShelfState.marketMonitoring) && !(root.tool==='sales' && ShelfState.salesMonitoring);onTriggered:root.run('query')}
 Timer{id:expiry;interval:15000;onTriggered:root.clearSecret()}
 Process{
  id:job;stdinEnabled:true
  command:[ShelfState.pythonExecutable,Quickshell.shellPath('island-shelf/dashboard_tools.py')]
  onStarted:{write(root.request+'\n');root.request=''}
  stdout:StdioCollector{onStreamFinished:{
   try{
    const data=JSON.parse(text)
    if(data.error){root.error=data.error;return} // what was typed stays: without a key the next try would keep the old one
    if(root.lastAction!=='query'){secret.text='';cryptoSecret.text='';twelveSecret.text=''}
    if(data.configuration!==undefined){root.configuration=data.configuration;root.configuring=true;base.text=data.configuration.base || 'https://api.plane.so';workspace.text=data.configuration.workspace || '';project.text=data.configuration.project || '';symbols.text=(data.configuration.symbols || ['IBM']).join(', ');refreshChoice.currentIndex=Math.max(0,root.refreshIntervals.indexOf(data.configuration.refreshSeconds || 0));stockProvider.currentIndex=data.configuration.provider==='alpha' ? 1:0;stockIntraday.checked=data.configuration.intraday!==false;stockMonitor.checked=data.configuration.monitor===true;stockTicker.currentIndex=Math.max(0,stockTicker.model.indexOf(data.configuration.ticker || ''))}
    else if(data.secret!==undefined){if(root.shown && !IslandBus.locked){root.revealedId=data.id;root.revealedValue=data.secret;expiry.restart()}}
    else if(root.tool==='stocks' && data.alerts!==undefined && !data.rows){root.stockChanged(data)}
    else if(data.pinnedIds!==undefined){root.result=Object.assign({},root.result,{rows:(root.result.rows || []).map(row=>Object.assign({},row,{pinned:data.pinnedIds.includes(row.id)}))})}
    else if(data.readTaskIds!==undefined){root.result=Object.assign({},root.result,{newTasks:[]})}
    else if(data.message){root.configuring=false;root.error='';root.refreshAfterExit=true;if(root.tool==='stocks')ShelfState.reloadMarketMonitoring();if(root.tool==='sales')ShelfState.reloadSalesMonitoring();if(root.tool==='aiStats')ShelfState.reloadAiReceipts()}
    else {root.result=data
     if(root.tool==='plane'){
      if(!root.projects.includes(root.projectFilter))root.projectFilter=''
      if(!(data.states || []).includes(root.stateFilter))root.stateFilter=''
      root.selectedTask=(data.rows || []).find(row=>row.id===root.selectedTask?.id) || null
     }
     root.refreshSeconds=data.refreshSeconds || 0;if(root.lastAction==='saveLicense')root.resetLicenseForm();if(root.tool==='stocks')ShelfState.consumeMarketData(data);if(root.tool==='sales')ShelfState.consumeSalesData(data);if(root.tool==='plane' && (data.notifyTasks || []).length && root.visible && !IslandBus.locked)ShelfState.send({action:'activity',activity:{id:'plane-assignment',kind:'task',title:I18n.tr('New assigned tasks'),subtitle:I18n.tr('%1 new tasks').arg(data.notifyTasks.length),ttl:8}})}
   }catch(_){root.error=I18n.tr('The tool returned an invalid response.')}
  }}
  onExited:code=>{if(!root.shown || IslandBus.locked)root.clearSecret();if(code!==0)root.error=I18n.tr('The tool could not finish.');if(root.refreshAfterExit){root.refreshAfterExit=false;Qt.callLater(()=>root.run('query'))}}
 }
 ColumnLayout{
  anchors.fill:parent;spacing:ShelfStyle.gap
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:root.tool==='keys' && root.compact && root.result.rows ? I18n.tr('%1 licenses').arg(root.result.rows.length):root.titles[root.tool] || '';color:ShelfStyle.primary;font.family:ShelfStyle.displayFamily;font.pixelSize:ShelfStyle.title;font.weight:Font.DemiBold;elide:Text.ElideRight}
   BusyIndicator{visible:job.running;running:visible;Layout.preferredWidth:20;Layout.preferredHeight:20}
   ShelfButton{visible:root.tool==='keys' && !root.compact && !root.licenseForm;icon:'plus';accessibleLabel:I18n.tr('Add license');enabled:!job.running;onClicked:root.editLicense({})}
   ShelfButton{visible:!root.compact && root.tool!=='keys';flat:true;icon:'notch/settings.svg';accessibleLabel:I18n.tr('Configure connection');enabled:!job.running;onClicked:root.run('configuration')}
   ShelfButton{visible:root.compact;flat:true;icon:'external';accessibleLabel:I18n.tr('Open tool');onClicked:ShelfState.openDetail(root.tool)}
   ShelfButton{visible:!root.editingKey;flat:true;icon:'notch/refresh-cw.svg';accessibleLabel:I18n.tr('Refresh');enabled:!job.running;onClicked:root.run('query')}
  }
  Text{visible:!!root.error;text:root.error;color:'#ffb4aa';font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;wrapMode:Text.WordWrap;Layout.fillWidth:true}
  Rectangle{
   visible:root.tool==='keys' && !root.compact && !root.licenseForm
   Layout.fillWidth:true;implicitHeight:Math.min(104,totals.implicitHeight+20);radius:14;color:ShelfStyle.surface
   Flickable{anchors.fill:parent;anchors.margins:8;contentWidth:width;contentHeight:totals.implicitHeight;clip:true;boundsBehavior:Flickable.StopAtBounds
   ScrollBar.vertical:ShelfScrollBar{}
   RowLayout{id:totals;width:parent.width;spacing:0;uniformCellSizes:true
    Repeater{model:root.licenseValues
     delegate:ColumnLayout{
      required property string modelData
      required property int index
      Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1;Layout.alignment:Qt.AlignTop;spacing:3
      Text{Layout.fillWidth:true;text:modelData;textFormat:Text.PlainText;horizontalAlignment:Text.AlignHCenter;color:ShelfStyle.primary;font.family:ShelfStyle.displayFamily;font.pixelSize:16;font.weight:Font.DemiBold;minimumPixelSize:10;fontSizeMode:Text.HorizontalFit;elide:Text.ElideRight}
      Text{Layout.fillWidth:true;text:[I18n.tr('Paid'),I18n.tr('Retail value'),I18n.tr('Savings'),I18n.tr('Licenses')][index];horizontalAlignment:Text.AlignHCenter;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11;elide:Text.ElideRight}
     }
    }
   }
   }
  }
  RowLayout{
   visible:!root.configuring && (['plane','keys'].includes(root.tool) ? !root.compact && !root.editingKey:!['aiStats','openrouter'].includes(root.tool) && ((root.result.rows || []).length>4 || !!root.search))
   Layout.fillWidth:true
   TextField{Layout.fillWidth:true;Layout.preferredWidth:1;implicitHeight:32;leftPadding:12;rightPadding:12;text:root.search
    placeholderText:root.tool==='plane' ? I18n.tr('Search tasks, projects…'):root.tool==='keys' ? I18n.tr('Search by app, vendor, email or URL…'):I18n.tr('Search')
    onTextEdited:root.search=text;color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body
    background:Rectangle{radius:12;color:'#2b2b30'}
   }
   ShelfChoice{visible:root.tool==='plane';Layout.preferredWidth:158;model:[I18n.tr('All projects')].concat(root.projects);currentIndex:Math.max(0,root.projects.indexOf(root.projectFilter)+1);onActivated:index=>root.projectFilter=index ? root.projects[index-1]:''}
  }
  RowLayout{visible:!root.compact && root.tool==='plane' && !root.configuring;Layout.fillWidth:true
   ShelfButton{text:I18n.tr('Pinned');selected:root.pinnedOnly;onClicked:root.pinnedOnly=!root.pinnedOnly}
   Flickable{
    Layout.fillWidth:true;Layout.preferredHeight:36;contentWidth:chips.implicitWidth;contentHeight:36;clip:true;boundsBehavior:Flickable.StopAtBounds
    Row{id:chips;spacing:5
     Repeater{model:root.tool==='plane' ? [''].concat(root.result.states || []):[]
      delegate:ShelfButton{
       required property string modelData
       readonly property int count:modelData ? root.stateCounts[modelData] || 0:root.matchingRows.length
       text:(modelData || I18n.tr('All'))+'  '+count
       selected:root.stateFilter===modelData
       selectedColor:'#304966'
       badge:!modelData ? (root.result.newTasks || []).length:0
       onClicked:{root.stateFilter=modelData;if(!modelData && !job.running)root.run('readTasks')}
      }
     }
    }
    ScrollBar.horizontal:ScrollBar{policy:ScrollBar.AsNeeded}
   }
  }
  RowLayout{visible:!root.compact && root.tool==='aiStats' && !root.configuring;Layout.fillWidth:true
   ShelfChoice{Layout.fillWidth:true;model:[I18n.tr('All time'),I18n.tr('Today'),I18n.tr('This week'),I18n.tr('This month')];currentIndex:Math.max(0,['all','today','week','month'].indexOf(root.selectedScope));onActivated:index=>{root.selectedScope=['all','today','week','month'][index];root.run('query')}}
  }
  StockCards{visible:root.tool==='stocks' && !root.configuring && (root.result.rows || []).length>0;Layout.fillWidth:true;Layout.fillHeight:root.compact;Layout.preferredHeight:root.compact ? Math.max(110,root.height-44):152;Layout.maximumHeight:root.compact ? Infinity:152;quotes:root.shownRows
   selectedSymbol:root.compact ? '':alertSymbol.currentText
   onSelected:symbol=>{
    if(root.compact){ShelfState.openDetail('stocks');return}
    const index=alertSymbol.model.indexOf(symbol)
    if(index>=0){alertSymbol.currentIndex=index;alertThreshold.forceActiveFocus()}
   }
  }
  Text{visible:root.tool==='stocks' && root.compact && !(root.result.rows || []).length && !job.running;Layout.fillWidth:true;Layout.fillHeight:true;text:I18n.tr('Refresh to load the watchlist.');verticalAlignment:Text.AlignVCenter;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
  ScrollView{
   id:scroll;objectName:'dashboard-tool-scroll-view';visible:!(root.tool==='stocks' && root.compact);Layout.fillWidth:true;Layout.fillHeight:true;clip:true;contentWidth:availableWidth;rightPadding:16
   ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
   ScrollBar.vertical:ScrollBar{id:toolScroll;objectName:'dashboard-tool-scrollbar';parent:scroll;anchors.right:parent.right;anchors.top:parent.top;anchors.bottom:parent.bottom;implicitWidth:10;hoverEnabled:true;policy:ScrollBar.AsNeeded
    contentItem:Item{implicitWidth:10;implicitHeight:20
     Rectangle{objectName:'dashboard-tool-scroll-thumb';anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;width:toolScroll.hovered || toolScroll.pressed ? 8:4;height:parent.height;radius:width/2;color:'#98989e';opacity:toolScroll.active || toolScroll.hovered || toolScroll.pressed ? .85:0
      Behavior on width{NumberAnimation{duration:110}}
      Behavior on opacity{NumberAnimation{duration:150}}
     }
    }
   }
   ColumnLayout{objectName:'dashboard-tool-form';width:scroll.availableWidth;spacing:10
    ColumnLayout{visible:root.configuring;Layout.fillWidth:true;spacing:8
     Text{visible:root.tool!=='aiStats';text:I18n.tr('Credentials stay in your login keyring.');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;Layout.fillWidth:true;wrapMode:Text.WordWrap}
     TextField{id:base;visible:root.tool==='plane';Layout.fillWidth:true;placeholderText:I18n.tr('Plane HTTPS address');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
     TextField{id:workspace;visible:root.tool==='plane';Layout.fillWidth:true;placeholderText:I18n.tr('Workspace slug');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
     TextField{id:project;visible:root.tool==='plane';Layout.fillWidth:true;placeholderText:I18n.tr('Project ID (empty for all projects)');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
     TextField{id:symbols;visible:root.tool==='stocks';Layout.fillWidth:true;placeholderText:I18n.tr('Symbols, separated by commas');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
    }
    ColumnLayout{visible:root.configuring && root.tool==='stocks';Layout.fillWidth:true;spacing:8
     Text{Layout.fillWidth:true;text:I18n.tr('Symbols: AAPL, RELIANCE.NS, ^NSEI, CRYPTO:BITCOIN. Free providers may rate-limit requests.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption}
     RowLayout{Layout.fillWidth:true
      Text{text:I18n.tr('Stock provider');Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
      ShelfChoice{id:stockProvider;objectName:'stock-provider';Layout.preferredWidth:180;model:['Yahoo Finance','Alpha Vantage']}
     }
     RowLayout{Layout.fillWidth:true
      Text{text:I18n.tr('Load intraday charts');Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
      Tahoe.TahoeSwitch{id:stockIntraday;checked:true}
     }
     RowLayout{Layout.fillWidth:true
      Text{text:I18n.tr('Ticker beside the island');Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
      ShelfChoice{id:stockTicker;Layout.preferredWidth:180;model:[I18n.tr('None')].concat(symbols.text.split(',').map(s=>s.trim().toUpperCase()).filter(s=>s && (!stockProvider.currentIndex || s.startsWith('CRYPTO:'))))}
     }
     RowLayout{Layout.fillWidth:true
      Text{text:I18n.tr('Monitor alerts and ticker');Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
      Tahoe.TahoeSwitch{id:stockMonitor}
     }
     Text{Layout.fillWidth:true;text:I18n.tr('Monitoring runs while unlocked, even with this panel closed. Manual refresh uses a five-minute monitoring interval. Alpha Vantage intraday data may require a paid entitlement. Continuous stock tickers use Yahoo market-session metadata; crypto tickers are always available.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption}
     TextField{id:twelveSecret;Layout.fillWidth:true;echoMode:TextInput.Password;placeholderText:I18n.tr('Twelve Data key (optional Yahoo fallback)');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;background:Rectangle{radius:8;color:'#2b2b30'}}
     TextField{id:cryptoSecret;Layout.fillWidth:true;echoMode:TextInput.Password;placeholderText:I18n.tr('CoinGecko demo key (optional)');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;background:Rectangle{radius:8;color:'#2b2b30'}}
    }
    AiOptions{id:aiOptions;visible:root.configuring && root.tool==='aiStats';Layout.fillWidth:true;configuration:root.configuration}
    SalesOptions{id:salesOptions;visible:root.configuring && root.tool==='sales';Layout.fillWidth:true;configuration:root.configuration}
    RowLayout{visible:root.configuring;Layout.fillWidth:true
     Text{text:I18n.tr('Refresh while open');Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body}
     ShelfChoice{id:refreshChoice;Layout.preferredWidth:160;model:root.tool==='aiStats' ? [I18n.tr('24 hours'),I18n.tr('12 hours'),I18n.tr('6 hours'),I18n.tr('1 hour'),I18n.tr('Manual')]:[I18n.tr('15 minutes'),I18n.tr('5 minutes'),I18n.tr('1 minute'),I18n.tr('Manual')];currentIndex:3}
    }
    TextField{id:licenseName;visible:root.editingKey;Layout.fillWidth:true;placeholderText:I18n.tr('License name');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
    TextField{id:secret;visible:(root.configuring && root.tool!=='aiStats') || (root.editingKey);Layout.fillWidth:true;echoMode:TextInput.Password;placeholderText:root.tool==='keys' ? (root.editingLicense ? I18n.tr('Leave empty to keep current key'):I18n.tr('Product key')):root.tool==='stocks' ? I18n.tr('Alpha Vantage key (optional with Yahoo)'):I18n.tr('API key (leave empty to keep current)');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;placeholderTextColor:ShelfStyle.secondary;background:Rectangle{color:'#2b2b30';radius:8}leftPadding:10;rightPadding:10;Accessible.name:placeholderText}
    RowLayout{visible:root.configuring || (root.editingKey);Layout.fillWidth:true
     Item{Layout.fillWidth:true}
     ShelfButton{text:I18n.tr('Cancel');visible:root.configuring || root.editingKey;onClicked:{root.configuring=false;root.clearSecret();if(root.editingKey)root.resetLicenseForm()}}
     ShelfButton{objectName:'tool-config-save';text:I18n.tr('Save');enabled:!job.running && (root.tool!=='keys' || (!!licenseName.text.trim() && (!!secret.text || !!root.editingLicense)));onClicked:{if(root.tool==='keys')root.run('saveLicense',{id:root.editingLicense,name:licenseName.text,credential:secret.text,vendor:vendor.text,email:purchaseEmail.text,url:productUrl.text,paid:paid.text,retail:retail.text,currency:currency.text,notes:licenseNotes.text});else root.run('configure',root.configurationValues())}}
    }
    ShelfButton{visible:root.editingKey;text:root.licenseDetails ? I18n.tr('Hide purchase details'):I18n.tr('Purchase details');onClicked:root.licenseDetails=!root.licenseDetails}
    ColumnLayout{visible:root.editingKey && root.licenseDetails;Layout.fillWidth:true;spacing:8
     TextField{id:vendor;Layout.fillWidth:true;placeholderText:I18n.tr('Developer / vendor');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
     TextField{id:purchaseEmail;Layout.fillWidth:true;placeholderText:I18n.tr('Purchase email');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
     TextField{id:productUrl;Layout.fillWidth:true;placeholderText:I18n.tr('Product / download URL');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
     RowLayout{Layout.fillWidth:true
      TextField{id:paid;Layout.fillWidth:true;placeholderText:I18n.tr('Paid');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
      TextField{id:retail;Layout.fillWidth:true;placeholderText:I18n.tr('Retail value');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
      TextField{id:currency;Layout.preferredWidth:70;text:'USD';maximumLength:3;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
     }
     TextField{id:licenseNotes;Layout.fillWidth:true;placeholderText:I18n.tr('Purchase notes');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;background:Rectangle{radius:8;color:'#2b2b30'}}
     ShelfButton{visible:!!root.editingLicense;text:I18n.tr('Cancel editing');onClicked:root.resetLicenseForm()}
    }
    Rectangle{visible:root.tool==='plane' && !!root.selectedTask && !root.configuring;Layout.fillWidth:true;implicitHeight:taskDetails.implicitHeight+24;radius:12;color:ShelfStyle.surface
     ColumnLayout{id:taskDetails;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:12;spacing:8
      RowLayout{Layout.fillWidth:true
       Text{Layout.fillWidth:true;text:root.selectedTask?.title || '';wrapMode:Text.WordWrap;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;font.weight:Font.DemiBold;textFormat:Text.PlainText}
       ShelfButton{flat:true;icon:'close';accessibleLabel:I18n.tr('Close details');onClicked:root.selectedTask=null}
      }
      Text{Layout.fillWidth:true;text:[root.selectedTask?.project,root.selectedTask?.value,root.selectedTask?.dueDate].filter(Boolean).join(' · ');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;textFormat:Text.PlainText}
      Text{Layout.fillWidth:true;text:root.selectedTask?.description || I18n.tr('No description.');wrapMode:Text.WordWrap;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;textFormat:Text.PlainText}
     }
    }
    Text{visible:!!root.result.summary && root.tool!=='keys';text:root.result.summary || '';color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;Layout.fillWidth:true;wrapMode:Text.WordWrap;textFormat:Text.PlainText}
    OpenRouterCard{visible:root.tool==='openrouter' && !root.configuring && !!root.result.title;Layout.fillWidth:true;report:root.result;compact:root.compact;selectedScope:root.selectedScope;onScopeSelected:scope=>{root.selectedScope=scope;root.run('query')};onAddCredits:Qt.openUrlExternally('https://openrouter.ai/settings/credits')}
    AiReceipt{visible:root.tool==='aiStats' && !root.compact && !root.configuring;Layout.fillWidth:true;report:root.result;onDaySelected:day=>{root.selectedScope=day;root.run('query')}}
    Repeater{model:root.configuring || root.editingKey || ['stocks','openrouter'].includes(root.tool) || (root.tool==='aiStats' && !root.compact) ? []:root.tool==='sales' ? root.shownRows.map(row=>root.salesRow(row)):root.shownRows
     delegate:Rectangle{
      id:entry;required property var modelData;Layout.fillWidth:true;implicitHeight:root.tool==='keys' ? root.compact ? 30:110:root.tool==='plane' && !root.compact ? 96:modelData.detail ? 64:48;radius:root.tool==='keys' ? 14:ShelfStyle.smallRadius;color:root.tool==='keys' && root.compact ? 'transparent':ShelfStyle.surface
      ColumnLayout{anchors.fill:parent;anchors.margins:root.tool==='keys' && root.compact ? 4:12;spacing:3
       RowLayout{Layout.fillWidth:true;spacing:10
        ShelfIcon{visible:root.tool==='keys';icon:'key';size:14;color:ShelfStyle.primary}
        Text{text:entry.modelData.title || '';Layout.fillWidth:true;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;elide:Text.ElideRight;textFormat:Text.PlainText}
        Text{text:root.tool==='keys' && root.compact ? (entry.modelData.paid ? (entry.modelData.currency || 'USD')+' '+entry.modelData.paid:'—'):entry.modelData.id===root.revealedId ? root.revealedValue:entry.modelData.value || '';color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;elide:Text.ElideRight;Layout.maximumWidth:root.width*.5;textFormat:Text.PlainText}
       }
       Text{visible:root.tool==='keys' && !root.compact;Layout.fillWidth:true;elide:Text.ElideRight;text:[entry.modelData.vendor,entry.modelData.email,entry.modelData.paid ? I18n.tr('Paid %1 %2').arg(entry.modelData.currency).arg(entry.modelData.paid):''].filter(Boolean).join(' · ');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;textFormat:Text.PlainText}
       Text{visible:root.tool!=='keys' && !!entry.modelData.detail;Layout.fillWidth:true;elide:Text.ElideRight;text:root.tool==='plane' ? [entry.modelData.detail,entry.modelData.dueDate].filter(Boolean).join(' · '):entry.modelData.detail || '';color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;textFormat:Text.PlainText}
       Sparkline{visible:root.tool==='stocks' && (entry.modelData.chart || []).length>1;Layout.fillWidth:true;Layout.preferredHeight:42;values:entry.modelData.chart || [];lineColor:(entry.modelData.change || 0)>=0 ? '#30d158':'#ff453a';backgroundColor:'transparent'}
       Text{visible:root.tool==='stocks';Layout.fillWidth:true;text:entry.modelData.stale ? I18n.tr('Cached · %1').arg(entry.modelData.error || ''):[entry.modelData.provider,entry.modelData.rangeLabel,(entry.modelData.chart || []).length<2 ? I18n.tr('Chart unavailable'):''].filter(Boolean).join(' · ');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;textFormat:Text.PlainText}
       RowLayout{visible:!root.compact && root.tool==='plane';Layout.fillWidth:true
        Item{Layout.fillWidth:true}
        ShelfButton{text:I18n.tr('Details');onClicked:root.selectedTask=entry.modelData}
        ShelfButton{text:entry.modelData.pinned ? I18n.tr('Unpin'):I18n.tr('Pin');enabled:!job.running;onClicked:root.run('pinTask',{id:entry.modelData.id})}
       }
       RowLayout{visible:!root.compact && root.tool==='keys';Layout.fillWidth:true
        Item{Layout.fillWidth:true}
        ShelfButton{visible:!!entry.modelData.url;icon:'external';accessibleLabel:I18n.tr('Product page');onClicked:Qt.openUrlExternally(entry.modelData.url)}
        ShelfButton{icon:'edit';accessibleLabel:I18n.tr('Edit');enabled:!job.running;onClicked:root.editLicense(entry.modelData)}
        ShelfButton{icon:'eye';selected:entry.modelData.id===root.revealedId;accessibleLabel:entry.modelData.id===root.revealedId ? I18n.tr('Hide'):I18n.tr('Reveal');enabled:!job.running;onClicked:{if(entry.modelData.id===root.revealedId)root.clearSecret();else root.run('revealLicense',{id:entry.modelData.id})}}
        ShelfButton{icon:'copy';accessibleLabel:I18n.tr('Copy');enabled:!job.running;onClicked:root.run('copyLicense',{id:entry.modelData.id})}
        ShelfButton{icon:'trash';accessibleLabel:I18n.tr('Remove');enabled:!job.running;onClicked:{removeDialog.licenseId=entry.modelData.id;removeDialog.open()}}
       }
      }
     }
    }
    SalesReport{visible:root.tool==='sales' && !root.configuring && !root.compact;Layout.fillWidth:true;report:root.result;hideAmounts:root.salesHidden}
    Rectangle{visible:root.tool==='stocks' && !root.compact && !root.configuring && (root.result.rows || []).length>0;Layout.fillWidth:true;implicitHeight:alertsForm.implicitHeight+24;radius:ShelfStyle.cardRadius;color:'#e6202024'
     ColumnLayout{id:alertsForm;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:12;spacing:8
     Text{text:I18n.tr('Price alerts');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;font.weight:Font.DemiBold}
     RowLayout{Layout.fillWidth:true
      ShelfChoice{id:alertSymbol;objectName:'stock-alert-symbol';Layout.fillWidth:true;model:(root.result.rows || []).map(row=>row.id)}
      ShelfChoice{id:alertMode;objectName:'stock-alert-mode';Layout.preferredWidth:120;model:[I18n.tr('Above'),I18n.tr('Below'),I18n.tr('Change %')]}
      TextField{id:alertThreshold;objectName:'stock-alert-threshold';Layout.preferredWidth:90;placeholderText:I18n.tr('Threshold');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;background:Rectangle{radius:8;color:'#2b2b30'}}
      ShelfButton{objectName:'stock-alert-add';text:I18n.tr('Add');enabled:!job.running && !!alertThreshold.text.trim() && Number.isFinite(Number(alertThreshold.text)) && Number(alertThreshold.text)>=0;onClicked:root.run('saveAlert',{symbol:alertSymbol.model[alertSymbol.currentIndex],mode:['above','below','change'][alertMode.currentIndex],threshold:alertThreshold.text})}
     }
     Text{Layout.fillWidth:true;text:I18n.tr('An alert fires once after crossing its threshold, not on its initial baseline. Adding an alert enables monitoring.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption}
     Repeater{model:root.result.alerts || []
      RowLayout{required property var modelData;Layout.fillWidth:true
       Text{Layout.fillWidth:true;text:modelData.symbol+' · '+({above:I18n.tr('Above'),below:I18n.tr('Below'),change:I18n.tr('Change %')})[modelData.mode]+' '+modelData.threshold+(modelData.fired ? ' · '+I18n.tr('Triggered'):'');color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;elide:Text.ElideRight;textFormat:Text.PlainText}
       ShelfButton{visible:!!modelData.fired;text:I18n.tr('Rearm');enabled:!job.running;onClicked:root.run('rearmAlert',{id:modelData.id})}
       ShelfButton{text:I18n.tr('Remove');enabled:!job.running;onClicked:root.run('deleteAlert',{id:modelData.id})}
      }
     }
    }
    }
    Text{visible:!job.running && !root.configuring && !root.editingKey && root.shownRows.length===0;text:root.result.title ? (root.tool==='plane' && root.compact ? I18n.tr('Pin tasks in full view to show them here.'):I18n.tr('No items to display.')):I18n.tr('Refresh to load this tool.');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;Layout.fillWidth:true;wrapMode:Text.WordWrap}
    Rectangle{visible:!!root.result.note;Layout.fillWidth:true;implicitHeight:providerNote.implicitHeight+16;radius:ShelfStyle.smallRadius;color:'#cc1c1c20'
     Text{id:providerNote;anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:8;text:root.result.note || '';color:'#d1d1d6';font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.caption;wrapMode:Text.WordWrap;textFormat:Text.PlainText}
    }
   }
  }
 }
 Dialog{id:removeDialog;anchors.centerIn:parent; width:Math.min(root.width-24,360);padding:16;palette.text:ShelfStyle.primary;palette.buttonText:ShelfStyle.primary;palette.button:ShelfStyle.surface;palette.window:ShelfStyle.surface;background:Rectangle{radius:16;color:MenuBarMetrics.darkPopupFill;border.width:1;border.color:'#30ffffff'}property string licenseId:'';title:I18n.tr('Remove this saved license?');modal:true;standardButtons:Dialog.Ok|Dialog.Cancel;onAccepted:{root.clearSecret();root.run('deleteLicense',{id:licenseId})}}
}
