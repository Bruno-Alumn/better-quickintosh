#!/usr/bin/env python3
"""Runtime adapter; graphical Nix programs get a GPU wrapper, not host executables."""
import fcntl, json, os, shutil, subprocess, sys
from pathlib import Path

HOME=Path.home()
ROOT=HOME/'.local/share/quickintosh'
STATE=HOME/'.local/state/quickintosh-arch'

def environment(bundle):
    env=dict(os.environ)
    env['PATH']=str(ROOT/'bin')+':'+str(bundle/'runtime/bin')+':'+env.get('PATH','/usr/bin:/bin')
    env['RICE_SHELL_MANIFEST']=str(ROOT/'shells.json')
    env['RICE_CATALOG']=str(ROOT/'rices.json')
    env['RICE_SHELL_STATE_DIR']=str(STATE/'rice')
    env['QUICKINTOSH_BIN']=str(ROOT/'bin')
    env['QUICKINTOSH_CLI']=str(ROOT/'bin/quickintosh')
    env['QUICKINTOSH_PLATFORM']='arch'
    env['QUICKINTOSH_ORIGINAL_LD_LIBRARY_PATH']=os.environ.get('QUICKINTOSH_ORIGINAL_LD_LIBRARY_PATH',os.environ.get('LD_LIBRARY_PATH',''))
    # GUI wrappers add their own Qt paths. Never mix Arch Qt plug-ins with Nix Qt.
    for key in ['QT_PLUGIN_PATH','QML_IMPORT_PATH','QML2_IMPORT_PATH','QT_QPA_PLATFORMTHEME']:
        env.pop(key,None)
    env['XDG_DATA_DIRS']=str(bundle/'runtime/share')+':'+env.get('XDG_DATA_DIRS','/usr/local/share:/usr/share')
    env['XDG_CURRENT_DESKTOP']='Quickintosh:Hyprland'
    env['XDG_SESSION_DESKTOP']='quickintosh'
    env['XDG_SESSION_TYPE']='wayland'
    env['QT_QPA_PLATFORM']='wayland'
    env['QT_QPA_PLATFORMTHEME']='xdgdesktopportal'
    env['NIXOS_OZONE_WL']='1'
    env['MOZ_ENABLE_WAYLAND']='1'
    env['XCURSOR_THEME']='MacTahoe-cursors'
    env['XCURSOR_SIZE']='31'
    env['HYPRCURSOR_THEME']='MacTahoe-cursors'
    env['HYPRCURSOR_SIZE']='31'
    env['XCURSOR_PATH']=str(bundle/'runtime/share/icons')+':'+str(HOME/'.icons')+':/usr/share/icons'
    return env

def graphics_command(command, data):
    if not data.get('graphics'):return command
    directory=Path(data['graphics'])/'bin'
    choices=[directory/name for name in ['nixGLIntel','nixGLNvidia','nixGL'] if (directory/name).is_file()]
    if not choices:choices=list(directory.glob('nixGLNvidia-*'))
    if not choices:raise RuntimeError('GPU wrapper missing; reinstall with --graphics mesa/nvidia, or diagnose before choosing none')
    return [str(choices[0]),*command]

def ensure_user_bus(host, env):
    # A failed compositor launch can leave both the address and a dead socket.
    # A private dbus-run-session would strand PipeWire and systemd activation.
    ctl = host+'systemctl'
    env['DBUS_SESSION_BUS_ADDRESS'] = 'unix:path='+env['XDG_RUNTIME_DIR']+'/bus'
    probe = [host+'busctl','--user','--timeout=3s','call','org.freedesktop.DBus',
             '/org/freedesktop/DBus','org.freedesktop.DBus','GetId']
    def ready():
        try:
            return subprocess.run(probe,env=env,stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL,timeout=5).returncode == 0
        except subprocess.TimeoutExpired:
            return False
    if ready():
        return
    unit = 'user@'+str(os.getuid())+'.service'
    if subprocess.run([ctl,'is-active','--quiet',unit],env=env).returncode:
        print('Quickintosh: restoring the systemd user manager for this login.',file=sys.stderr)
        if subprocess.run([ctl,'start',unit],env=env).returncode:
            raise RuntimeError('Unable to start '+unit+'. Check your systemd login session.')
    if not ready():
        raise RuntimeError('The login D-Bus is unavailable. Check '+unit+' and dbus.socket.')


def restore_displays(bundle,env):
    # Hyprland's preferred mode may be 60 Hz even on a 240 Hz panel. Use the
    # same confirmed transaction as Settings and respect any pending preview.
    config=Path(env.get('XDG_CONFIG_HOME',str(HOME/'.config')))
    if not (config/'quickintosh/displays/saved.json').is_file():
        return
    try:
        result=subprocess.run([sys.executable,'-I','-B',bundle/'shell/tools/display-manager.py'],
                              input='{"action":"restore"}\n',env=env,text=True,
                              capture_output=True,timeout=20,check=True)
        reply=json.loads(result.stdout.strip().splitlines()[-1])
        if not reply.get('ok'):
            print('Quickintosh: display restore:',reply.get('error','failed'),file=sys.stderr)
    except (OSError,ValueError,IndexError,subprocess.SubprocessError) as error:
        print('Quickintosh: display restore:',error,file=sys.stderr)


def session_running():
    # Hyprland can overwrite the desktop names in the D-Bus activation environment.
    # Only the session supervisor holds this lock, and the file survives logout.
    runtime=os.environ.get('XDG_RUNTIME_DIR')
    if not runtime or not os.environ.get('WAYLAND_DISPLAY'):
        return False
    try:
        with (Path(runtime)/'quickintosh-session.lock').open('r') as lock:
            try:
                fcntl.flock(lock,fcntl.LOCK_SH|fcntl.LOCK_NB)
            except BlockingIOError:
                return True
    except OSError:
        pass
    return False

def main(argv):
    if not argv:raise RuntimeError('Command required')
    data=json.loads((STATE/'installation.json').read_text())
    bundle=Path(data['bundle']).resolve(strict=True)
    env=environment(bundle)
    if data.get('platform'):
        env['QUICKINTOSH_ISOLATED']='1'
        env['QUICKINTOSH_FONT_DIR']=str(bundle/'runtime/share/fonts')
        env['KITTY_CONFIG_DIRECTORY']=str(HOME/'.config/quickintosh/kitty')
    if data.get('ardia'):
        env['QUICKINTOSH_ARDIA_CLI']=data['ardia']+'/bin/ardia'
        env['PATH']=data['ardia']+'/bin:'+env['PATH']
        env['XDG_DATA_DIRS']=data['ardia']+'/share:'+env['XDG_DATA_DIRS']
    if data.get('discord'):
        env['PATH']+=':'+data['discord']+'/bin'
        env['XDG_DATA_DIRS']+=':'+data['discord']+'/share'
    if data.get('platform')=='nixos':
        env['QUICKINTOSH_PLATFORM']='nixos'
    host='/run/current-system/sw/bin/' if data.get('platform')=='nixos' else '/usr/bin/'

    name,*args=argv
    aliases={'quickintosh':'quickintosh','quickintosh-finder':'quickintosh-finder','quickintosh-quicklook':'quickintosh-quicklook'}
    name=aliases.get(name,name)
    own_session=os.environ.get('QUICKINTOSH_SESSION')=='1'
    if name=='quickintosh-finder' and args==['--gapplication-service']:
        own_session=own_session or os.environ.get('XDG_SESSION_DESKTOP')=='quickintosh' or session_running()
    gui={'quickintosh','quickintosh-finder','rice-file-manager','kitty','noctalia','noctalia-legacy','caelestia','eqsh'}
    inspect_only=bool(args and args[0] in ['ipc','list','log','--help','--version','brightness','settings-restore'])
    lifecycle=name=='rice-shell' and (not args or args[0] not in ['status','list','capabilities'])
    if not own_session and data.get('platform') and name=='quickintosh' and args[:2]==['spotify-queue','--launch']:
        os.execvp('flatpak',['flatpak','run','com.spotify.Client',*args[2:]])
    if not own_session and ((name in gui and not inspect_only) or lifecycle or name=='quickintosh-session-ready'):
        raise RuntimeError('Enter the isolated Quickintosh session first; refusing to start/control a desktop inside another session')
    if name=='quickintosh-doctor':
        if data.get('platform')=='nixos':
            pam_status={'ready':Path('/etc/pam.d/quickintosh-lock').is_file()}
        else:
            pam=subprocess.run(['/usr/bin/python3',str(bundle/'arch/pam_setup.py'),'--doctor'],text=True,stdout=subprocess.PIPE,check=False)
            try:pam_status=json.loads(pam.stdout)
            except ValueError:pam_status={'ready':False,'error':'Host PAM diagnosis failed'}
        checks={k:shutil.which(k,path=env['PATH']) for k in ['Hyprland','hyprctl','quickintosh','rice-shell','playerctl','matugen','grim','wl-copy']}
        if data.get('platform'):
            for command in ['kdeconnect-cli','kdeconnect-app','flatpak']:
                checks[command]=shutil.which(command,path=host)
        checks['hyprland_lua']=Path(data['config']).is_file()
        checks['special_workspace_helpers']=all((ROOT/'scripts'/name).is_file() for name in ['special-toggle.sh','toggle-special-left.sh','toggle-special-right.sh','toggle-special-public.sh','toggle-special-scratchpad.sh'])
        status={'commands':checks,'bundle':str(bundle),'graphics':data.get('graphics'),
                'pam_lock':Path('/etc/pam.d/quickintosh-lock').is_file(),'host_pam':pam_status,'session':os.environ.get('XDG_CURRENT_DESKTOP','')}
        print(json.dumps(status,indent=2));return 0 if all(checks.values()) and pam_status.get('ready') else 1
    if name=='quickintosh-auth-check':
        if data.get('platform')=='nixos':
            raise RuntimeError('This credential check is available on Arch only')
        script=bundle/'arch/auth-check.py'
        clean=dict(os.environ)
        for key in ('LD_LIBRARY_PATH','LD_PRELOAD','PYTHONPATH','PYTHONHOME'):clean.pop(key,None)
        os.execve('/usr/bin/python3',['python3','-I',str(script)],clean)
    if name=='quickintosh-session':
        if args:raise RuntimeError('Session accepts no arguments')
        if os.environ.get('WAYLAND_DISPLAY') or os.environ.get('DISPLAY'):
            raise RuntimeError('Start from a TTY/display manager after leaving the current graphical session; it will not be replaced automatically')
        if not os.environ.get('XDG_RUNTIME_DIR'):
            raise RuntimeError('A systemd login session is required')
        runtime=Path(os.environ['XDG_RUNTIME_DIR'])
        lock=(runtime/'quickintosh-session.lock').open('a')
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise RuntimeError('Quickintosh is already running')
        ensure_user_bus(host,env)
        env['QUICKINTOSH_SESSION']='1'
        if data.get('platform') and not (HOME/'.config/user-dirs.dirs').exists():
            subprocess.run([bundle/'runtime/bin/xdg-user-dirs-update'],env=env,check=False)
        # nixGL is selected once by the installer. Keep the watchdog and the
        # compositor on the same graphics stack and the same pinned version.
        hypr_wrapper=HOME/'.local/lib/libinput-macos/hyprland-macos-scroll'
        hypr_bin=str(hypr_wrapper) if os.access(hypr_wrapper,os.X_OK) else str(bundle/'runtime/bin/Hyprland')
        command=graphics_command([str(bundle/'runtime/bin/start-hyprland'),'--path',
                                  hypr_bin,'--no-nixgl','--',
                                  '--config',data['config']],data)
        try:return subprocess.call(command,env=env)
        finally:
            subprocess.run([str(ROOT/'bin/rice-shell'),'stop'],env=env,check=False)
            if data.get('platform'):
                # Logout can destroy the Wayland socket before the router stops.
                subprocess.run([str(bundle/'runtime/bin/quickintosh-desktop-profile'),'leave'],env=env,check=True)
            subprocess.run([host+'systemctl','--user','stop','quickintosh-portal-hyprland.service',
                            'quickintosh-graphical-session.target'],env=env,check=False)
    if name=='quickintosh-session-ready':
        ensure_user_bus(host,env)
        subprocess.run([host+'systemctl','--user','daemon-reload'],env=env,check=False)
        subprocess.run([host+'dbus-update-activation-environment','--systemd','WAYLAND_DISPLAY','XDG_CURRENT_DESKTOP','XDG_SESSION_DESKTOP','XDG_SESSION_TYPE','HYPRLAND_INSTANCE_SIGNATURE','PATH','XDG_DATA_DIRS'],env=env,check=False)
        # graphical-session.target refuses a direct start. Bring it up via our
        # own target before any portal with Requisite=graphical-session.target.
        subprocess.run([host+'systemctl','--user','start','quickintosh-graphical-session.target'],
                       env=env,check=True)
        restore_displays(bundle,env)
        if not data.get('platform') and (HOME/'.config/systemd/user/quickintosh-discord-watch.service').is_file():
            subprocess.run([host+'systemctl','--user','start','--no-block','quickintosh-discord-watch.service'],env=env,check=False)
        # Disabled KDE Connect auto-activation (replaced by native Rust tailclip-rs + on-demand LocalSend)
        # if data.get('platform') and Path(host+'kdeconnect-cli').is_file():
        #     subprocess.Popen([host+'kdeconnect-cli','--list-devices'],env=env,stdout=subprocess.DEVNULL)
        if data.get('platform') and (STATE/'spotify-pending').is_file():
            subprocess.Popen([sys.executable,'-I','-B',str(bundle/'arch/spotify_setup.py')],env=env)
        native_polkit=HOME/'.local/bin/macos-polkit-agent'
        if native_polkit.is_file():
            polkit_env={k:v for k,v in env.items() if k not in ('LD_LIBRARY_PATH','LD_PRELOAD')}
            subprocess.Popen([str(native_polkit)],env=polkit_env,start_new_session=True)
        else:
            agent=bundle/'runtime/libexec/polkit-gnome-authentication-agent-1'
            if agent.is_file():subprocess.Popen([str(agent)],env=env,start_new_session=True)
        subprocess.run([host+'systemctl','--user','stop','xdg-desktop-portal-hyprland.service'],env=env,check=False)
        subprocess.run([host+'systemctl','--user','start','quickintosh-portal-hyprland.service'],env=env,check=False)
        subprocess.run([host+'systemctl','--user','restart','xdg-desktop-portal.service'],env=env,check=False)
        return 0
    if name=='quickintosh' and args==['boot-screen']:
        return 0
    if name=='quickintosh-finder' and '--gapplication-service' not in args and '--new-window' not in args:
        args=['--new-window',*args]
    target=bundle/'runtime/bin'/name
    if name=='quickintosh' and (ROOT/'bin/quickintosh-overlay').is_file():
        target=ROOT/'bin/quickintosh-overlay'
    if name=='xdg-desktop-portal-hyprland':
        target=bundle/'runtime/libexec'/name
        if not target.exists():target=bundle/'runtime/lib'/name
    if not target.is_file():raise RuntimeError('Command not included in this bundle: '+name)
    command=[str(target),*args]
    graphical=name in ['quickintosh','quickintosh-finder','rice-file-manager','kitty','noctalia','noctalia-legacy','caelestia','eqsh']
    graphical=graphical or name=='xdg-desktop-portal-hyprland'
    if graphical and not (args and args[0] in ['ipc','list','log','--help','--version','brightness','settings-restore']):
        command=graphics_command(command,data)
    os.execvpe(command[0],command,env)
if __name__=='__main__':
    try:sys.exit(main(sys.argv[1:]))
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as error:print('Quickintosh: '+str(error),file=sys.stderr);sys.exit(1)
