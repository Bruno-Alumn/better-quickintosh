.pragma library
function discordKey(value) {
    const text=String(value || '').toLowerCase();
    const patterns=[['discord-canary','discord[-_. ]?canary'],['discord-ptb','discord[-_. ]?ptb'],['equibop','equibop'],['discord','discord(?:[-_. ]stable)?']];
    for(const pair of patterns)if(new RegExp('(?:^|[/_. -])'+pair[1]+'(?:$|[/_. -])').test(text))return pair[0];
    return '';
}
// Chromium names a web app's window "<browser>-<app id or address>-<profile>".
// Same rule in window_identity.py. Returns {browser, name} or null.
function webApp(id) {
    const m=/^(brave|chrome|google-chrome|chromium|msedge|microsoft-edge|vivaldi|opera)-(.+)-(?:default|profile[ _]\d+)$/i.exec(String(id || ''));
    if(m)return {browser:({chrome:'google-chrome',msedge:'microsoft-edge',brave:'brave-browser'})[m[1].toLowerCase()] || m[1].toLowerCase(),
        // An address keeps its path after "__"; an app id says nothing to a person.
        name:/^[a-p]{32}$/i.test(m[2]) ? '' : m[2].split('__')[0]};
    return /^crx_+[a-p]{32}$/i.test(String(id || '')) ? {browser:'',name:''} : null;
}
// True when `part` stands in `whole` as a word: "ghostty" in "com.mitchellh.ghostty", not "obs" in "obsidian".
function hasWord(whole,part) {
    const letter=c=>c!==undefined && /[a-z]/i.test(c);
    for(let i=whole.indexOf(part);i>=0;i=whole.indexOf(part,i+1))
        if(!(letter(whole[i-1]) && letter(part[0])) && !(letter(whole[i+part.length]) && letter(part[part.length-1])))return true;
    return false;
}
function same(a,b) {
    if(!a || !b)return false;
    a=String(a).toLowerCase();b=String(b).toLowerCase();
    if(a===b)return true;
    // Only Quickintosh Settings aliases share this identity; never substring-match them.
    const settingsAliases=['settings-app','org.quickintosh.settings','__settings-app__'];
    const leftSettings=settingsAliases.includes(a);
    const rightSettings=settingsAliases.includes(b);
    if(leftSettings || rightSettings)return leftSettings && rightSettings;
    // A web app is not its browser and a game is not Steam, though the names contain them.
    const own=id=>webApp(id)!==null || /^steam_app_\d+$/.test(id);
    if(own(a) || own(b))return false;
    const left=discordKey(a),right=discordKey(b);
    if(left || right)return !!left && left===right;
    return hasWord(a,b) || hasWord(b,a);
}
