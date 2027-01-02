.pragma library
// What a secondary click on a Dock icon offers. Pure data: labels are translation
// keys unless `literal`, and DockMenu.qml performs the action named by `id`.

function appKind(key) {
    const text = String(key || '').toLowerCase();
    if (text === 'launchpad' || text === '__launchpad__') return 'launchpad';
    if (['settings-app', '__settings-app__', 'org.quickintosh.settings'].includes(text)) return 'settings';
    if (['org.gnome.nautilus', 'quickintosh-finder', 'nautilus'].includes(text)) return 'finder';
    if (text === 'org.quickintosh.calculator' || text === 'quickintosh-calculator') return 'calculator';
    if (text === 'ardia' || text === 'quickintosh-ardia') return 'ardia';
    return '';
}

// Windows also go to special:minimized, where a tag (`hidden`) marks those of a hidden application.
function minimized(window) { return !window.hidden && /^special:(hidden_qimin_|minimized)/.test(window.wsName || '') || /^(finder|shell)-minimized:/.test(window.address || ''); }
function hidden(window) { return !minimized(window) && (!!window.hidden || /^special:hidden_/.test(window.wsName || '')); }
// Addresses that the compositor itself can move, pin or focus.
function native(window) { return /^0x[0-9a-f]+$/i.test(window.address || ''); }

function item(id, label, extra) { return Object.assign({id: id, label: label, enabled: true}, extra || {}); }
function divider() { return {separator: true}; }

// Drop empty groups so that dividers never lead, trail or repeat.
function join(groups) {
    const result = [];
    for (const group of groups) {
        if (!group.length) continue;
        if (result.length) result.push(divider());
        result.push(...group);
    }
    return result;
}

function windowItems(windows, name) {
    // A single window that only repeats the application's name says nothing new.
    return windows.slice().sort((a, b) => String(a.title || '').localeCompare(String(b.title || ''))).map(w => item('window', w.title || name, {
        literal: true, value: w.address,
        mark: minimized(w) ? 'minimized' : w.focusOrder === 0 && !hidden(w) ? 'active' : ''
    }));
}

function ownItems(kind, context) {
    const running = context.windows.length > 0;
    if (kind === 'finder') return [
        item('finder', 'New Finder Window', {value: ''}), divider(),
        item('finder', 'Home', {value: 'home'}), item('finder', 'Desktop', {value: 'desktop'}),
        item('finder', 'Documents', {value: 'documents'}), item('finder', 'Downloads', {value: 'downloads'}),
        item('finder', 'Network', {value: 'network'})
    ];
    if (kind === 'settings') return (context.settingsPages || []).map(page => item('settings', page.title, {literal: true, value: page.id}));
    if (kind === 'calculator') return ['Basic', 'Scientific', 'Programmer', 'Convert'].map(mode => item('calculator', mode, {value: mode.toLowerCase()}));
    // Ardia answers these commands only while it is running.
    if (kind === 'ardia') return running ? [
        item('ardia', 'New Window', {value: 'newWindow'}), item('ardia', 'New Incognito Window', {value: 'newIncognitoWindow'}),
        item('ardia', 'New Tab', {value: 'newTab'})
    ] : [];
    return [];
}

function playerItems(player) {
    if (!player) return [];
    return [
        item('player', player.playing ? 'Pause' : 'Play', {value: 'toggle', enabled: !!player.canToggle}),
        item('player', 'Next Track', {value: 'next', enabled: !!player.canNext}),
        item('player', 'Previous Track', {value: 'previous', enabled: !!player.canPrevious})
    ];
}

function optionItems(kind, context) {
    const result = [];
    result.push(item('keep', 'Keep in Dock', {checked: !!context.pinned}));
    if (kind !== 'launchpad') result.push(item('login', 'Open at Login', {checked: !!context.autostart, enabled: !!context.pinned}));
    if (context.desktopId && !kind) result.push(item('reveal', 'Show in Finder', {value: context.desktopId}));
    const groups = [result];
    const movable = context.windows.filter(native);
    if (movable.length) {
        const everywhere = context.assignment === 'all' || (!context.assignment && movable.every(w => w.pinned === true));
        const here = Number.isInteger(context.assignment) && context.assignment === context.currentSpace;
        groups.push([
            {header: true, label: 'Assign To'},
            item('assign', 'All Desktops', {value: 'all', checked: everywhere}),
            item('assign', 'This Desktop', {value: 'this', checked: here}),
            item('assign', 'None', {value: 'none', checked: !everywhere && !context.assignment})
        ]);
    }
    if (context.recent) groups.push([item('forget', 'Remove from Recents'), item('block', 'Never Show in Recents')]);
    return join(groups);
}

function separatorMenu(options) {
    const scale = options.minimizeEffect === 'scale';
    return [
        item('toggle-hiding', options.hoverToReveal ? 'Turn Hiding Off' : 'Turn Hiding On'),
        item('toggle-magnification', options.magnificationEnabled ? 'Turn Magnification Off' : 'Turn Magnification On'),
        item('positions', 'Position on Screen', {submenu: [
            item('dock-position', 'Left', {context:'dock-position', value:'left', checked:options.position==='left'}),
            item('dock-position', 'Bottom', {context:'dock-position', value:'bottom', checked:options.position==='bottom'}),
            item('dock-position', 'Right', {context:'dock-position', value:'right', checked:options.position==='right'})
        ]}),
        item('effects', 'Minimize Using', {submenu: [
            item('minimize-effect', 'Genie Effect', {value:'genie', checked:!scale}),
            item('minimize-effect', 'Scale Effect', {value:'scale', checked:scale})
        ]}),
        divider(),
        item('settings', 'Dock Settings…', {value:'desktop'})
    ];
}

function appMenu(context) {
    const kind = appKind(context.key);
    const windows = context.windows;
    const running = windows.length > 0;
    const declared = (context.actions || []).filter(a => a.name)
        // Finder's own entry already opens a window.
        .filter(a => kind !== 'finder' || a.id !== 'new-window')
        .map(a => item('action', a.name, {literal: true, value: a.id}));
    const own = ownItems(kind, context);
    const tasks = own.concat(declared);
    // Terminals open another window when launched again; most other applications
    // would only come to the front, so they are not offered this.
    if (running && !tasks.length && !context.player && context.newWindow) tasks.push(item('launch', 'New Window'));
    const options = {id: 'options', label: 'Options', enabled: true, submenu: optionItems(kind, context)};
    const state = [];
    if (kind === 'launchpad') state.push(item('open', 'Open Launchpad'));
    else if (!running) state.push(item('open', 'Open', {context: 'action'}));
    else {
        state.push(item('overview', 'Show All Windows'));
        // What was minimized before the application was hidden does not count.
        const open = windows.some(w => native(w) && !hidden(w) && !minimized(w));
        state.push(!open && windows.some(hidden) ? item('show', 'Show') : item('hide', 'Hide', {enabled: open}));
        state.push(item('quit', kind === 'finder' ? 'Close All Windows' : 'Quit'));
    }
    const tasksGroup = kind === 'settings' && tasks.length ? [{id: 'pages', label: 'Go to', enabled: true, submenu: tasks}] : tasks;
    return join([windowItems(windows, context.name), playerItems(context.player), tasksGroup, [options], state]);
}

function build(context) {
    context = Object.assign({mode: 'app', windows: [], actions: []}, context);
    if (context.mode === 'trash') return join([
        [item('trash-open', 'Open Trash')],
        [item('trash-remove', 'Remove from Dock')],
        [item('trash-empty', 'Empty Trash', {enabled: context.trashCount > 0})]
    ]);
    if (context.mode === 'file') return join([
        [item('file-open', 'Open', {context: 'action'}), item('file-reveal', 'Show in Finder'), item('file-copy', 'Copy Path')],
        [item('file-remove', 'Remove from Dock')]
    ]);
    // The icon of one minimized window, not of its application.
    if (context.mode === 'window') return join([windowItems(context.windows, context.name), [item('quit', 'Close Window')]]);
    return appMenu(context);
}
