# Changelog

Versions follow `VERSION`. Until 1.0.0 every release is a pre-release: it passed
the offline checks but may not have run on the laptop yet. Each entry says so
under **Not tested**.

## 0.7.36 - 2027-01-02

A thirtieth pass: the shell knows when the screen is locked, and the lock screen speaks your language.

### Added

- **The lock screen speaks Spanish and Portuguese:** the date, the password field and the hints of Touch ID follow the
  language of Settings. They were always English.
- **True Tone** can be switched in the Display menu of the menu bar. It said "No compatible sensor" on every computer.

### Fixed

- **Locking the screen** reaches the shell. It only knew its own lock screen, which stands in when hyprlock fails, so
  behind the usual one it went on as if somebody were there. Now an open panel closes, a shown secret is hidden again,
  a dictation stops, a video wallpaper pauses, screen time is not counted, and folders, prices and hardware are not
  polled until the screen is unlocked.
- **Screen recordings and pinned screenshots** go on when the shell's own lock screen comes up. It ended the one and
  removed the others.
- **Menu bar:** a submenu without room on its right opens on the left of its menu instead of over it, and a label that
  is too long ends in "…".
- **Spanish and Portuguese:** "Stop recording", "Join" for a Wi-Fi network and the snooze button of an alarm fit
  their buttons, and the names of the display sizes in Settings are no longer cut off. The countdown before a shutdown, two lines of the lyrics and the microphone in Spotlight are translated.
- **Control Center:** a click on the camera and microphone notice closes it, so that it is not in front of the
  Settings it opens. "Wi-Fi Settings…" and "Ethernet Settings…" light up under the pointer like the others.
- **Brightness** changed in the Display menu no longer shows the brightness display as well, and with two displays only
  the icon of the one in use is lit.
- **Show Desktop:** Cmd+Tab right after F11 goes back to the app used last too. Ctrl+Up pressed several times in a row
  with Stage Manager no longer loses track of whether Mission Control is open.
- **Keyboard layout on the lock screen:** an unknown one shows nothing instead of "ES".
- **Saving a screenshot** in a folder whose name has a "#", "?" or "%" works.

### Not tested

On a laptop: this pass ran on the offline checks and in a virtual display only. Touch ID, a video wallpaper and a
dictation while the screen is locked, and the texts with a native speaker of Portuguese.

## 0.7.35 - 2027-01-02

A twenty-ninth pass: Mission Control, Stage Manager and Cmd+Tab work together, panels stay on the display they were
opened on, and Settings speaks Spanish and Portuguese throughout.

### Fixed

- **Mission Control and Stage Manager:** the apps beside the stage are in Mission Control from its first frame, and one
  that is chosen there stays on the stage. Before, it could be put away again while Mission Control was still closing.
  Ctrl+Up opens that same Mission Control while Stage Manager has apps beside the stage, and closes it again.
- **Cmd+Tab with Stage Manager:** a quick Cmd+Tab takes an app beside the stage to its own Space instead of pulling its
  window over to this one. Cmd+` also goes through the windows beside the stage, and Cmd+H hides them with their app.
- **Cmd+Tab:** held, it starts at the next app, as a quick press does, and not at another window of the same one. A
  pointer that merely rests where the panel opens no longer chooses. From the desktop, or with Show Desktop, it goes
  back to the app used last. Hiding an app in the panel (H) is the same as Cmd+H, so Cmd+Option+M brings it back.
- **Spaces:** switching to the next Space from the shell no longer waits a third of a second while Mission Control is
  closed, and works before it was opened once. A full screen window stays marked as the current Space while another
  display is in use.
- **Two displays:** the Apple menu, the menus of the menu bar, Edit Controls, the assistant, the app switcher and the
  volume and battery displays open on the display in use and stay there. Before, some kept to one display, and
  others jumped along with the pointer. The battery of a Bluetooth device shows under the icon clicked.
- **Settings in Spanish and Portuguese:** some 40 texts were still English, among them most of Focus and Mouse. Menus
  are as wide as their longest option, and a saved network, user or server called "Home" keeps its name.
- **Assistant:** the names of values in the help of its commands are translated, and `/key remove` no longer shows a
  translated word that is not a command.
- **Reduce Motion** in Settings also applies to the preview shown while a window snaps.
- **Auto-lock times** saved for the first time on a new account count at once, not only after the next login.
- **Less work in the background:** no search for Wi-Fi networks while the screen is locked, and a fan that runs at full
  speed gets the order once a minute instead of every two seconds.

### Not tested

On a laptop: this pass ran on the offline checks and in a virtual display only. Two real displays, the fan, Bluetooth
devices, and the texts with a native speaker of Portuguese.

## 0.7.34 - 2027-01-02

A twenty-eighth pass: clicks on the Dock and floating overlays stay on the shell, Dock menus and multi-Space app
switching behave like macOS, and selecting text in a maximized window leaves it maximized.

### Fixed

- **Clicks on shell surfaces:** clicking the Dock (including magnified icons), the open island, Stage Manager's rail,
  notification banners, Battery OSD, pinned screenshots/camera, or recording controls no longer passes through to focus
  the window behind them or reveal the desktop. Transparent margins around banners, Battery OSD, and the Dock still
  pass clicks through to windows behind them.
- **Maximized windows:** dragging to select text inside a window maximized with its own button no longer un-maximizes
  or snaps it, and clicking its restore button with slight pointer jitter no longer triggers snapping.
- **Dock, Spaces and multi-window apps:** clicking an open app's Dock icon stays on the current Space when it has a
  window there (or in Stage Manager's rail), and clicking the front app's icon again cycles to its windows on other
  Spaces. **Show All Windows** shows the app's windows across every Space, and opening an app assigned to a Space
  follows it there (from the Dock, Spotlight, Desktop, Notifications, or the island's Navigation widget).
- **Dock menu, Hide and Mission Control:** **Hide** in a Dock icon's menu waits for the menu to release the keyboard,
  leaves already-minimized windows minimized, hands keyboard focus to the next visible window, and updates its
  **Hide**/**Show** row immediately if opened right after unhiding. Clicking a minimized app's icon while Mission
  Control is open restores it with keyboard focus. Minimized window tiles get their own menu (**Close Window**), and
  **Show** appears when open windows are hidden even if another window is minimized.
- **Space switches with the pointer over the Dock:** switching Spaces no longer briefly hands keyboard focus to the
  desktop while the active-window query is in flight, which could bounce the display back to the previous Space when
  the pointer rested over the Dock.
- **Dock launching and layout:** clicking a slow-starting app keeps bouncing and avoids duplicate launches until its
  window opens; clicking an uninstalled app's icon notifies that it can't be opened without interrupting other starting
  apps; hovering the top of a magnified icon no longer auto-hides the Dock; a permanent Dock on the left or right
  reserves its screen edge cleanly and bounces inward on the right; the Auto-hide delay slider starts at 400 ms.
- **Stage Manager:** bringing a window from the rail raises it to the top as well as focusing it.
- **Downloads, Trash and translations:** the Downloads stack and island file tools follow the localized
  `XDG_DOWNLOAD_DIR`, sort by kind case-insensitively, guard empty **Put Back** requests, use singular/plural Trash
  confirmation text, and translate worker error messages in Spanish and Portuguese.

### Not tested

- On the laptop: it was off. Multi-monitor side-Dock click boxes, right-edge bounce, and hardware sensors/hotplug were
  checked only with unit tests and single-display virtual Hyprland runs.

## 0.7.33 - 2027-01-02

A twenty-seventh pass: every widget in every size, in three languages and both looks, and the first start on a new
account.

### Added

- **Weather in Fahrenheit:** Settings > Weather, or Language & Region. It stays Celsius until you change it.

### Fixed

- **Spotlight and Apps:** choosing an app that is open brings its window to the front. It got the keyboard, but stayed
  behind the windows that covered it.
- **First start:** on a new account, what was changed in Settings for widgets, the island, the place of the weather or the
  privacy indicators did nothing until the next login.
- **Weather without a place:** the widget says that none has been chosen and has a button for it; it said "Weather
  Unavailable". In Settings the field is there at once, and it tells which place was found, such as "Porto, Portugal", or
  that there is none with this name.
- **Widgets, medium:** the lowest part of Stopwatch, Display and Activity could be outside the card, and a running
  Timer's time and buttons could extend past its right edge.
- **Widgets, small:** the text of World Clock is large enough to read, and the buttons of the timer are below its ring, not
  on it.
- **Widgets in the light look:** Accessory Batteries was white on white, also in the gallery. The weather is dark on pale
  glass, and the knobs of Display and Volume have an edge.
- **Notes widget:** lines break between words. **Lyrics widget:** a new one was an empty card when there were no lyrics.
- **Times of an hour and more:** the music widget, the Focus widget and the Pomodoro of the island write 1:15:12 too, not
  75:12. That was missing in 0.7.32.
- **Live streams** have no length: that shows as "--:--", not as 0:00, the time so far or an absurd number.
- **Spanish and Portuguese:** Focus is "Concentración" and "Foco" everywhere, not the verb. Dates in Settings, on the lock
  screen and in the clock widgets, the cities of World Clock and "1 conectado" follow the language.
- **Spotlight, sums:** in Spanish and Portuguese "max(1.500, 2)" takes 1.500 as 1500.
- **Island:** after the volume no notification comes back when Settings has them off for the island.
- **Mission Control:** a window that goes to another Space just as it opens is left alone.
- **Stopwatch:** a damaged file of it is ignored, and does not show "NaN".

### Not tested

- On the laptop: it was off. Live streams were tried with a made-up player that says what Firefox and Chromium say.

## 0.7.32 - 2027-01-01

A twenty-sixth pass: the apps of the desktop itself behave like all others.

### Fixed

- **Mission Control (Control-Up):** Settings, Calculator and Activity Monitor are in it. They stayed where they were, among
  the small windows. Opening one of them closes it, as with any app, and ends Show Desktop too.
- **Mission Control:** with many windows, one that gets no smaller than its cell was pushed under the menu bar. It stays
  on the screen.
- **Hide Others:** it hides those three apps too.
- **Now Playing:** from one hour on the times are written as 1:15:12, not 75:12, in Control Center, in the island and on
  the lock screen. So is the timer in the island.

### Not tested

- On the laptop: it was off. Calculator and Activity Monitor were only tried with windows that have their names, Settings
  itself in a real Hyprland.

## 0.7.31 - 2027-01-01

A twenty-fifth pass: Spotlight counts as the language writes numbers and keeps tasks, and a notification stays while it is read.

### Fixed

- **Spotlight, sums:** in Spanish and Portuguese "1.500+500" is 2000, and "1.234,5" can be typed again. A point was always
  the decimal point, and conversions were written the English way: "1.125 km" for 1,125 km.
- **Spotlight, tasks:** holding Return marked a task as done, deleted it and went on with the next, until the list was
  empty. A double-click deleted one as well. And a task is shown as it was written: in Spanish, "one" became "uno".
- **Spotlight:** "Search or Ask" finds something when it is the first thing opened with the power-saving profile.
- **Island:** a notification stays while the pointer is on it. After the volume, the brightness or a change of Space it
  comes back; it was gone.
- **Desktop:** a click on a file soon after a window opened did not always take the keyboard, and Cmd+C or Cmd+V went to
  the window.
- **Media keys:** they control the player that is shown, not the first one that is open.
- **Stopwatch:** it goes on after the next login.
- **Mission Control:** a click of more than half a second chooses the window too.
- **Screenshots:** a scrolling one sounds the shutter again when it is done. That was lost in 0.7.30.
- **Spanish and Portuguese:** another 98 texts, among them those of shortcuts, Ethernet, the battery menu and the chat.
  They were in no catalog, so the check of 0.7.30 did not see them; now it does. Spanish says "Cerrando sesión...", not
  "Déconnexion...", at a log out from Spotlight.

### Not tested

- On the laptop: it was off. The media keys were tried through the shell, with two made-up players, not with real keys.

## 0.7.30 - 2027-01-01

A twenty-fourth pass: notes in the classic island are not lost, screenshots sound and say so at the right time, and Spanish and Portuguese have over 70 more texts.

### Fixed

- **Classic island, notes:** the first key typed in an existing note emptied it. What was typed is now also kept when the
  island closes before "Confirm", for a notification or a click outside.
- **Classic island, calendar:** events that are over are gone, and those of another day say so: "Tomorrow · 9:00 AM".
  They were listed as if they were today's.
- **Classic island:** the performance page says MB, GB and MB/s, not Mio, Gio and Mo/s. A computer that is plugged in and
  not charging says "Not Charging" or "Fully Charged", not "On Battery". The picture is the one chosen in Settings, and a
  Pomodoro break and the number of further tasks are not in French.
- **Screenshots:** the shutter sounds when a picture is taken. It sounded as soon as the selection opened, also for the
  color picker, for a recording and when nothing was taken at all.
- **Screenshots:** with the classic island, or none, a saved picture is announced with a notification. Nothing said so.
- **Screenshots:** "Flash only" and "Off" for the whole screen show no notice.
- **Save screenshot:** Return in the file name saves.
- **Spanish and Portuguese:** some 70 texts that were English now have a translation, among them the weather, batteries,
  network errors and the chat. Spanish no longer has French ("Ciel dégagé") or English in displays and audio effects.
- **Digital clock widget:** "Friday, January 1" in English and "viernes, 1 de enero" in Spanish. The two were swapped.
- **Weather widget:** the highest temperature is "Máx:" in Spanish and Portuguese, not "h".

### Not tested

- On the laptop: it was off. The battery texts were not seen with a real battery, and the picture in the classic island
  was loaded but not seen: the test computer cannot draw it round.

## 0.7.29 - 2027-01-01

A twenty-third pass: the classic island can stop an alarm, the Pomodoro keeps its lengths, and numbers and days follow the language.

### Fixed

- **Classic island:** a ringing alarm or a finished timer has its page with Stop, Snooze or Dismiss. The dashboard was
  there instead, too narrow, and nothing in the island stopped the ringing. A finished timer says "Time is up", not
  "Elapsed time".
- **Classic island:** the days of the month view are those of the language, from Sunday or Monday on. They were always
  the French ones.
- **Pomodoro:** the lengths of the session and the break are still there after the next login.
- **Date & Time settings:** the current time goes on while the page is open, and is not the one from the last visit.
- **Edit Widget:** the list of sizes says "Small, Medium, Large", not "s, m, l".
- **Calculator:** in Spanish it writes "1.234,5", as in Portuguese, and the key shows the comma.
- **Wallpaper:** the first change of "Change wallpaper" does not choose a copy of the picture that is already there.
- **Apple menu:** a key pressed while it closes does not open the menu beside it.

### Not tested

- On the laptop: it was off. The 12-hour times of the classic island (0.7.28) were now seen on a screen of the test
  computer, with made-up events and an alarm.

## 0.7.28 - 2026-12-31

A twenty-second pass: a Focus turns on with its apps, clearing the clipboard keeps what is pinned, and wallpapers take turns every day.

### Fixed

- **Focus:** "When Using Apps" turns the Focus on. The list held "firefox.desktop" and the window says "firefox", so it
  never did.
- **Clipboard:** after "Clear Clipboard History" pinned items and favorites stay in the island, as the question says. They
  were hidden there too. Spotlight goes on without them.
- **Wallpaper:** "Change wallpaper" also uses the pictures that come with the desktop: as favorites, and while there are
  none of your own. "1 day" counts from the last change, also while the computer is off; it began again at every start. In
  random order the same picture does not come twice in a row.
- **Menus:** Return or Space gives a command once. On a busy computer a short press could count as a held key and give it
  twice.
- **Island:** a ringing alarm and the calendar of the classic island show the time with the 12-hour clock too.

### Not tested

- On the laptop: it was off.

## 0.7.27 - 2026-12-31

A twenty-first pass: alarms take "7:30 PM", calendars follow the menu bar's clock, and the desktop sorts the right way round.

### Fixed

- **Alarms:** with a 12-hour clock the time is shown and typed as "7:30 PM". The field cut off the "PM" and saved the
  morning. "7:30 pm" and "7 p. m." work with a 24-hour clock too.
- **Desktop:** Sort By Date Modified puts the newest first and Size the largest. Both were the other way round.
- **Calendars:** the island's calendar and the calendar widget show times with the 12-hour clock ("6:00–7:30 PM"). The
  island's month begins on Sunday or Monday as the language has it, like the widget.
- **Quick tasks:** "hoy", "mañana", "pasado mañana", "depois de amanhã" and "day after tomorrow" choose the day. "Por la
  mañana" stays in the title. The example in the field names a list that exists; the Portuguese one was refused.
- **Spotlight:** its screenshot actions save where Settings says. Those of the screen and of an area do the same as
  Cmd+Shift+3 and Cmd+Shift+4.
- **Bluetooth settings:** no search icon alone in an empty row.
- **Menu bar:** a low battery shown as a percentage only is dark orange or dark red on a light bar, which can be read.

### Not tested

- On the laptop: it was off. A low battery on a light menu bar and found Bluetooth devices were not seen on a screen.

## 0.7.26 - 2026-12-31

A twentieth pass: the lock screen follows the 12-hour clock, and looking at the AI page no longer changes the provider.

### Fixed

- **Lock screen:** with a 12-hour clock in the menu bar the lock screen shows 9:41 as well, not 21:41. If that ever fails
  to start, the lock screen starts again with the clock it had before.
- **AI settings:** opening the page while signed in to ChatGPT set the provider back to ChatGPT. Now only signing in does.
- **Menu bar:** with the battery's icon off and its percentage on, only the percentage shows; the switch did nothing. With
  the date hidden, a 12-hour clock stays one.
- **Text capture:** works when one of the recognition languages is not installed. It uses those that are.
- **Bluetooth settings:** "No device found" no longer stands below the devices that were found.
- **Dock:** the stack of recent files tells how many there are when there are more than a hundred.

### Not tested

- On the laptop: it was off. Text capture was not run with real language files, nor the AI page with a real account, and
  no Bluetooth device was near.

## 0.7.25 - 2026-12-31

A nineteenth pass: the Trackpad page works on the laptop, Dock stacks tell how much is in a folder, and no sound setting ends in silence by accident.

### Fixed

- **Trackpad settings:** Tap to Click, Natural Scrolling, Disable While Typing, Two-Finger Secondary Click and Scrolling
  Speed change the laptop's trackpad. It had values of its own that won over them. What it does by default is the same.
  Scrolling Speed does not change browsers and Electron apps, which keep their own calibration.
- **Dock stacks:** a folder with more than a hundred items says so ("100 of 300 items") instead of giving 100 as the total.
  "Remove from Dock" works inside a subfolder of the stack too.
- **Sound settings:** choosing "Custom File" without having picked one asks for the file, and goes back to the sound from
  before when none is chosen. Notifications or calls were silent then.
- **Network and VPN settings:** the page is up to date when it comes to the front, also after a change in the connection
  editor or while Settings was closed. The loopback interface is no longer offered as a connection to switch off.
- **Light and Dark:** switching twice in quick succession cannot leave GTK's style file empty, and a style file that is a
  link stays one. An update no longer rewrites the settings of GTK 4 each time.
- **Sandboxed apps:** turning the Home Folder on again keeps comments and everything else in the app's permission file.
- **Stopwatch widget:** the copy behind glass panels no longer counts as one that shows hundredths.

### Not tested

- On the laptop: it was off. The trackpad settings follow from the source of Hyprland and were not tried on a trackpad.
- A real VPN, a real Flatpak app, incoming calls with a ringtone of one's own, and Cancel in the window that picks a sound.

## 0.7.24 - 2026-12-31

An eighteenth pass: other apps follow Light and Dark, and several controls in Settings do what they say.

### Fixed

- **Light and Dark:** GTK, Qt and KDE apps change with the desktop. The shell had the code for it but never ran it, so
  they stayed dark. An update keeps the light look too. The first start after this update tells the apps once.
- **Displays:** each press of − and + changes the scale. Some asked for a scale the display cannot have, and the one next
  to it was used. The scale in use is marked, also when it is not a round number, and an arrangement with such a scale is
  no longer applied again and again.
- **Sound:** Output lists only what can be heard, like the menu bar: no HDMI ports with nothing plugged in and no inner
  parts of the speakers' equalizer. The one in use is always listed.
- **Sandboxed apps:** turning the Home Folder off and on again gives an app back all it had. One that may read all files
  was left with the home folder alone.
- **Dock:** "Show" in the menu of a hidden app brings each window back to its own Space, as a click on the icon does. It
  put them all on the current one.
- **Night Shift:** with hours of your own, starting the shell again no longer undoes what you switched by hand.
- **Passwords:** the window of "Change Password…" stays open, so that its answer can be read.
- **Stopwatch:** while it runs with no hundredths on the screen it wakes the shell once a second, not thirty times.
- **Wi-Fi settings:** the switch is at the right edge, like every other.

### Not tested

- On the laptop: it was off. All of it ran in tests, and Light and Dark and the stopwatch in a test session as well.
- Real GTK and Qt apps changing their look, a Flatpak app on a real system, and a real display with a fractional scale.

## 0.7.23 - 2026-12-31

A seventeenth pass: the desktop gets the keyboard when it is clicked, hidden Wi-Fi networks can be joined, and widgets can be read on light cards.

### Fixed

- **Desktop:** a click on a file right after a window opened gives the desktop the keyboard. While the shell was busy it
  heard of that window only after the click, and left the keyboard with the window: Delete and Cmd+C went there.
  A picture that was replaced shows its new contents, and one that cannot be read shows the icon of its type instead of
  nothing. Duplicating several files is one step for Undo.
- **Wi-Fi:** "Other Network…" finds networks that do not broadcast their name. It stays open until the network is joined
  and says there what went wrong. Falling back to the network from before no longer closes the field for a password.
- **Mission Control:** a shortcut to another Space right after it closes is not taken back.
- **App menus:** going from one app to another and back no longer loses the app's own menus. A menu opened right after a
  click on another window acts on that window, not on the one from before.
- **App switcher:** holding Cmd for more than six seconds no longer switches by itself.
- **Recent items:** files that were deleted or moved are left out.
- **Lock screen:** after a pause it keeps showing the player that was playing. It asks for the position only while something plays.
- **Assistant:** a long recording is not given up after 25 seconds. Scrolling up while an answer comes in stays where it is.
  Approve and Decline can be reached with Tab and pressed with Return.
- **Quick Look:** a locked or damaged PDF gets a sentence instead of the command line of the program that failed.
- **Wallpaper settings:** the display menu shows the display that is being changed, also after one is plugged in or out.
- **Widgets:** on a light card, the title of Notes and the clouds of Weather can be read. The calendar leaves out what is
  over today and names the day of what is not today.

### Not tested

- On the laptop: it was off. Clicks on the desktop ran in a real Hyprland on GitHub, the rest in a test session without a
  graphics card. Joining a hidden network ran against a stand-in for `nmcli`, not a real network.
- Dragging files on the desktop with a real trackpad, a second real display, Bluetooth devices and Touch ID.

## 0.7.22 - 2026-12-31

A sixteenth pass: letters typed at once reach the emoji search, and the island's notes, reminders and timers keep what they hold.

### Fixed

- **Notes on the island:** opening a note that has plain line breaks and closing it again no longer joins its lines. Such a
  note is shown as it was typed, and a note that was only looked at is not saved.
- **Alarms:** an alarm whose time passed less than ten minutes before the shell started rings after all.
- **Timers** started from the widget or Control Center go on after the shell starts again, and ring if they ended meanwhile.
- **Reminders:** those that came while the computer was off for more than twelve hours are named in a notification; before,
  they were ticked off in silence. A click on the island puts a reminder away; it used to stay there until the shell
  started again. "In 1 hour 30 minutes" and "in 2 weeks" are understood.
- **Emoji and Spotlight:** what is typed right after the shortcut no longer gets lost now and then. The keys were sent as
  soon as the panel was there, and a window drops them until it is active, a moment later.
  Keys are also not held back for many seconds any more when the panel closes at once or the computer is busy.
- **Emoji:** Return right after the last letter takes the emoji that was typed, not the first of the list before it.
- **Weather:** "Madrid, ES", "Lima, PE", "Boston, MA" and others whose letters are also a state of Brazil find their city.
- **Clipboard on the island:** what Spotlight does not show (history switched off, cleared or too old) is not shown there
  either. Old entries are deleted also while recording is off.
- **Compress and convert:** videos with odd sides work, and a failure says why. Photos and videos chosen together each stay
  what they are. Grey pictures with 16 bits do not turn white as JPEG or WebP.
- **ZIP from the file tray:** links and empty folders are in it, and a folder that may not be read is named instead of left
  out. Unzip makes links too, as long as they stay inside the folder.
- **A watched folder** no longer makes the shell read the whole file tray every three seconds, and rests while the screen is locked.

### Changed

- **12 or 24 hours:** World Clock, Digital Clock, the personal clock, the island and Spotlight's preview follow the menu bar.
  A widget with a choice of its own keeps it. World Clock names the weekday in your language.
- **Dock:** with the light look the running dot and the divider can be seen on a dark wallpaper.
- **Control Center:** the music buttons are dimmed while nothing plays.
- **Settings:** Large Files measures the disk first instead of being greyed out without a reason; the longest recording is
  shown in minutes; the file name of screenshots has more room; Bluetooth hides Search while it searches; Find Scanners says
  what is missing.

### Not tested

- **Nothing from 0.7.15 on ran on the laptop: it is offline.** This version was checked offline and on GitHub, in a real
  Hyprland with a mouse, and stand-ins for the network, Bluetooth, sound and battery.
- With the processor kept busy on GitHub, the emoji search missed what was typed at once in 1 of 120 tries (39 of 80
  before). Without that load it missed none.
- With the processor kept busy, the highlight of a menu can still run past the row you want: the key repeats until
  Hyprland passes on its release.

## 0.7.21 - 2026-12-31

A fifteenth pass: the island's calendar, file tray and cleanup, and a calmer look in Dark.

### Fixed

- **Clean up spares what is in use.** The folder with recordings that were cut off is never offered. The review leaves
  what was used this week for you to choose, and the weekly clean-up skips a cache that is still read, where the disk
  records that. When an app writes to one of the chosen items, only that one stays.
- **Tasks from a synced calendar keep their day.** Changing the title of a task due late in the evening could move it by
  a day, and a task without a date got one. A repeating task is no longer ended by checking it off.
- **Events that repeat are shown** in the island's calendar from two months back to six months ahead, with skipped and
  moved days, not only for the next three days. They can be looked at there, not changed.
  With very many of them the range is shorter.
- Several files selected in the tray can be dragged together: pressing one of them no longer drops the others.
- **Music goes on past a song that is gone or damaged**; one missing file stopped the whole queue. Songs with Japanese
  wide spaces in their name are found, and one odd file name no longer stops the import of a folder.
- **Albums stay together**: a compilation was one album per singer, and a second disc was mixed into the first. For music
  that is already there, refresh its folder once, or add single songs again.
- With two players, pausing one no longer hands the controls to the other when that is silent.
- The large player in Control Center shows the cover of the album, and a Bluetooth sign only for a Bluetooth speaker.
- Dropping several songs on Playing Next adds all of them, and deleting a playlist does not leave you on its options.
- Developer tools on the island work again after a date that is out of range.
- Icons that should look dimmed, such as the lock beside a Wi-Fi network, are dimmed in Dark too.
- Login Items leaves out parts of the system that are not meant to be seen.

### Changed

- Keyboard shortcuts start with the everyday ones, those of the Mac have their own group, and actions without a key come
  last. Keys look as on the keyboard: "[", not "bracketleft".
- Battery, VPN, privacy indicators, game controllers and the display menu say less.
- GitHub runs the calendar tests too; they were skipped there.

### Not tested

- **Nothing from 0.7.15 on ran on the laptop: it is offline.** This version was checked offline and on GitHub, in a real
  Hyprland with a mouse, and stand-ins for the network, Bluetooth, sound and battery.
- The calendar was checked with small test files, not with a real account, and dragging several files from the tray only
  in the code. The music fixes were checked with small tests or in the code, not with real players.
- On GitHub, letters typed right after Cmd+Ctrl+Space did not reach the emoji search once. The cause is not found.
- On GitHub, with the processor kept busy, the highlight of a menu can run past the row you want: Hyprland passes on the
  release of the key late, and the key repeats until then. No key was lost; the shell cannot tell it from a held key.

## 0.7.20 - 2026-12-31

A fourteenth pass: Stage Manager, the tools on the island, music and cloud drives, and less in Settings.

### Fixed

- **Passwords stay out of sight.** The hotspot's new password was on a command line that every user of the computer can
  read, and the secret key of an S3 or Backblaze drive was shown as plain text in Settings.
- **Stage Manager.** Closing the last window of a stage gives the keyboard to the next one, Show Desktop does not
  rearrange the stages, an app that comes forward by itself or from its notification brings its stage, and an open or
  save dialog goes to the rail with its app, not in place of it.
- **Music plays the whole list.** A song from a long list brought only the 40 songs of its page; now up to 200 follow.
  With shuffle on, the song you choose is the first to play.
- Tools on the island say what is wrong instead of a general error, converted sales have cents, a copied license key is
  marked as a secret for clipboard managers where the installed `wl-copy` can, and AI usage does not count the results of tools as prompts.
- The teleprompter keeps what you type while it saves, starts again from the top after the end, and stops when the island
  closes; so does a voice recording.
- The progress bar of the media widget moves, and a slideshow goes on after a video that cannot be played.
- The Remote Server switch goes back when the server cannot start, and a hotspot that cannot start from Control Center
  says why. The hotspot page notices when the missing package is installed.
- An app that Spotlight brings forward does not take the keyboard back from the window you go to next. 0.7.18 made that
  rarer; now it is asked for once, the moment the panel is gone.
- In Launchpad, the first Left or Right selects the first app.

### Changed

- **Settings says less.** Cards do not repeat the name of their page, empty lists and a picker with nothing to pick are
  hidden, and in English the sound devices are called "Output device" and "Input device".
- Without a printer, the shell looks for one every two minutes instead of every 20 seconds.

### Not tested

- **Nothing from 0.7.15 on ran on the laptop: it is offline.** This version was checked offline and on GitHub, in a real
  Hyprland with a mouse, and stand-ins for the network, Bluetooth, sound and battery.
- The hotspot, music, cloud drives, the island's tools and the media widgets were only checked in the code and with small
  tests, not with a real network, player or account.

## 0.7.19 - 2026-12-31

A thirteenth pass: the keyboard stays where you type, and Settings says less.

### Fixed

- **Typing no longer jumps to the desktop.** When a copy on the desktop ended, or a selected file went away, the desktop
  took the keyboard from the window you were typing in, where Return renames and Delete moves files to the Trash.
- **A reply on the island is not cut off.** Another notification, Caps Lock or a volume key took the keyboard away in the
  middle of it, and often the text too. Escape or a click elsewhere leaves the reply and gives the window its keyboard
  back; nothing did.
- After Paste, Undo or another action from the menu bar on the desktop, the desktop has the keyboard again.
- On a busy laptop the Dock keeps the keyboard after Control-F3; it could lose it at once.
- An icon in the Dock can be dragged after using the Dock by keyboard; it was dropped at once.
- A click on the wallpaper leaves the widget gallery its keyboard, for its search and for Escape.
- Two Bluetooth devices can be connected one right after the other. The first was forgotten while it was pairing.
- The lock screen does not show the video or reload the lyrics of the track before.

### Changed

- **Settings says less.** Pages do not repeat their name as a heading, Wi-Fi no longer tells you to set up what is
  connected, Software Update hides buttons that cannot work, and "Restore" for the keyboard, mouse and trackpad shows
  only when there is something to restore. Weather is one short list.
- The weather widget no longer shows "––" when there is no weather.

### Not tested

- **Nothing from 0.7.15 on ran on the laptop: it is offline.** This version was checked offline and on GitHub, in a real
  Hyprland with a mouse, and stand-ins for the network, Bluetooth, sound and battery.
- Dragging in the Dock after using it by keyboard, and the lock screen's lyrics and video were only checked in the code
  and with small tests. Real Bluetooth devices, Touch ID and closing the lid were not tried.

## 0.7.18 - 2026-12-31

A twelfth pass: files on the desktop, Quick Look, compressing pictures, and less filler on screen.

### Fixed

- **Files on the desktop can be dragged again.** Since 0.7.10 Hyprland let go of the mouse button as soon as a file or the
  wallpaper was pressed, so no drag and no selection band began. A file dropped on a folder goes into it; it only changed
  places with the folder. Dragging a selected folder a little no longer moves the other selected files into it.
- **A compressed picture looks the same.** Transparent PNGs with a palette lost their transparency, photos lost their
  colour profile and looked duller, and a transparent picture turned into JPEG or PDF got a black background; it is
  white now. Location and camera details are still removed.
- **Markup keeps the size of a photo.** A 12-megapixel picture came out with about a third of its pixels. What is transparent
  stays white instead of near-black, and Markup in Quick Look can be used before the first screenshot of a session.
- **Quick Look** shows documents line by line, with words whole ("Quick intosh" is "Quickintosh"), slides in order, and
  the numbers of a spreadsheet, not just its words. Books with `&nbsp;` in them are no longer empty, an archive that was
  only half downloaded lists what is there, and a gigantic picture opens without its size instead of an error.
- An app opened from Spotlight no longer takes the keyboard back from the window you go to right after it, on a busy laptop.
- Two big copies, or a VPN that does not answer, no longer hold up everything else in Quick Look and Settings.
- A watched folder in the tray notices new files however many there are, and hidden files do not count.
- Look Up finds "don't" and "o'clock". A screenshot name cannot begin with a dot, which hid the file.
- Weather is right again after midnight, and every clock and time on screen follows the 12 or 24 hours you chose.
- App Activity does not offer to quit the parts that lock the laptop and keep it awake.

### Changed

- **Less filler.** App Activity says one line when it is empty instead of drawing an empty chart. About This PC leaves
  out what it does not know. Explanations that repeated the control next to them are gone, headings look the same on
  every page, and a shortcut that is not set says "None".
- The display and sound menus say "Keep Awake", "Cooler Boost" and "No Sound Outputs" in place of longer sentences.
- The emoji picker has a title, and its category tabs are icons that come with it. They were empty boxes where a
  certain symbol font was missing.
- An app without an icon gets a plain one in the Dock, not pink squares.

### Not tested

- **Nothing from 0.7.15 on ran on the laptop: it is offline.** This version was checked offline and on GitHub, in a real
  Hyprland with a mouse, and stand-ins for the network, Bluetooth, sound and battery.
- Markup and compression with real photos, and dragging desktop files between two real displays.
- Real Bluetooth devices, Touch ID and closing the lid.

## 0.7.17 - 2026-12-31

An eleventh pass: safer daemons, fewer wakeups, everyday bugs, and one look for Settings in Light and Dark.

### Fixed

- **Calculator.** √, x², sin and the others act on the last number, not on the whole sum: 10 + 9 √ is 13. `mr` puts the memory into the sum instead of replacing it. sin 30° is 0.5, tan 90° is an error, 1 ÷ 3 × 3 is 1, and (3 − 8)² is 25. The programmer's mode keeps open brackets. Pasting `1,234.56`, `$12` or `3,5` works, letters are ignored where they mean nothing, and ± pressed twice takes itself back. History is grouped by day.
- **Battery history** is collected from login on, not only once Settings was opened. Several samples in one minute no longer count as ten minutes of use each. The page says "Not Charging" or "Fully Charged" when that is so.
- **Weather** finds "Los Angeles, CA", "London, UK" and "Georgetown, Guyana".
- **Spotlight**: 100 + 10% is 110, and conversions show seven digits: 1 mile is 1.609344 km.
- **Keyboard shortcuts**: a letter, Return or an arrow without ⌘, ⌥ or ⌃ is refused, because it could no longer be typed anywhere. Shift with a number and keys such as ñ can be recorded.
- **Emoji search** puts the best name first: "star" finds ⭐ before 🤩.
- **Storage** finds files with accents whatever the case, and shows dates in local time.
- **Timer**: a minute more leaves a paused timer paused and its progress right.
- **Servers**: Connect pressed twice no longer saves the server twice.
- **The laptop locks before sleep even after `quickintosh-helperd` crashed.** Nothing started it again before the next
  login or reload. `hypr/keep-running.sh` does now, and also for `quickintosh-ambientd`; a deploy that brings it
  restarts both, so that it counts at once.
- The clipboard history goes on when its watcher ends, and a menu bar plugin whose command never returns is asked again.
- Fewer wakeups on battery: the island asks for the pointer less often while it rests and not on the lock screen, the
  lock screen polls itself only while it is locked, reminders wake the shell when one is near and not every second, and helpers of a
  missing service are retried less and less often.

### Changed

- **Settings, in Light and in Dark.** Small buttons are grey; blue is for the one action that a sheet is about. Cards
  stand out from the window in Dark. The buttons and sliders of the Dynamic Island page can be seen in Light. "Connected"
  is a green that can be read on white. A button that is off says which program is missing. Privacy no longer lists the
  desktop itself, and Game Controllers stops saying "Connecting…" when the service does not answer.

### Not tested

- **Nothing of this version ran on the laptop, nor did 0.7.15 and 0.7.16: it is offline.** They were checked offline
  and on GitHub, in a real Hyprland with stand-ins for the network, Bluetooth, sound and battery.
- Whether the daemons come back after a crash in a real session, and what the fewer wakeups save on battery.
- Real Bluetooth devices, a second real display, Touch ID and closing the lid.

## 0.7.16 - 2026-12-30

A tenth pass, for bugs and for looks: the assistant, reminders, the lists of Control Center, and Settings.

### Fixed

- **The assistant writes a file with code blocks in it whole.** It stopped at the first ``` inside, so a README
  was cut off, and a command in the rest could be offered as one to run. Where it is not clear where a file ends,
  nothing is written, nothing after it is offered, and the assistant is asked once to write it again.
- The assistant takes text out of a file, and knows paths with spaces, in quotes and with `~`. A change it writes
  wrongly gets an answer instead of silence.
- A question that begins with a path ("/etc/fstab: what is noatime?") goes to the assistant; it was refused as an
  unknown command. `/chat` finds conversations by their titles, and own providers with capitals in their names work.
- Reminders understand "March 5th", "5 March", "Jan 2, 2028" and "12/25"; "tonight at 8" is this evening. A date
  that does not exist stays in the text, 29 February waits for a leap year, and a time that is past means tomorrow.
  "3 marbles" and "1.5 l of milk" are no dates. Russian dates can have a year.
- The calendar turns to the right month when you go on while it is still turning.
- Activity Monitor does not offer to end what the session runs on (`systemd`, `start-hyprland`).
- The lock screen and the clock widgets follow the 12-hour clock everywhere.
- Solid colours can be found under Favorites in the wallpaper settings.
- The lists in Control Center (Wi-Fi, Bluetooth, Ethernet) work with the keyboard, and the list follows it.
  Return on the network in use opens its menu.
- Settings says things in words: "Playing audio" for "Stream/Output/Audio", the date as a date, "16 GB" of memory
  for what is built in, durations in seconds and minutes.

### Changed

- Settings: buttons, switches and pop-up menus are the same on each page, long texts show how they begin, and a
  number of labels are spelled and capitalised as on a Mac.
- Menus: rows are aligned with their headings, Cut has its icon, Move to Trash is not red, and dark glass is
  easier to read over a bright wallpaper.
- The weather widget says so when there is no weather, in place of zeros.
- The weather widget shows its text whole, and the speakers beside the volume slider have the same size.

### Not tested

- **Nothing of this version ran on the laptop, nor did 0.7.15: it was offline.** Both were checked offline and on
  GitHub, in a real Hyprland with stand-ins for the network, Bluetooth, sound and battery.
- Real Bluetooth devices, a second real display, Touch ID and closing the lid.

## 0.7.15 - 2026-12-30

Nine passes through the whole desktop: data that could get lost, windows and displays, Settings, sound,
Quick Look, and the keyboard nearly everywhere. New: Control-F3 moves the keyboard to the Dock.

The programs that start the shell now come along with an update of Quickintosh.

### Fixed

- **After an update of Quickintosh, the shell would have started without anything of this project, or with
  parts of the old Quickintosh.** The two programs that start it were made by hand on the laptop and never
  deployed. `deploy.sh` now makes them from the installed Quickintosh.
- `deploy.sh plugin` finds the headers of the installed Quickintosh's Hyprland by itself, and its checks look
  at that Hyprland. Before, it stopped on the laptop.
- The unit of the screen sharing portal is Quickintosh's own again; ours was an old copy of it.
- The tick in the tools of Cmd+Shift+5 can be seen on a light accent colour; it was white on it.
- No "not responding" box of Hyprland any more. It came up over an app that was only waiting for the password
  dialog. Force Quit (Cmd+Option+Esc) is there for an app that hangs.
- Force Quit (Cmd+Option+Esc) lists each open app once, with the memory of all its processes. It listed every
  process, the desktop itself first and selected. Other processes come up when you type; the desktop never does.
- Search shows an app with the icon it has in the Dock: Finder had a file cabinet.
- `quickintosh-ambientd` refuses a command it does not know. It waited for a minute and a half instead.
- Escape leaves Mission Control.
- The sound sliders of Control Center are at zero while the sound is off, and moving one turns the sound on.
  They showed the old volume.
- The battery menu lists the apps that use energy, with their name and icon and with all the processes they
  started. It listed single processes, like "python3.14". Another process comes up only when it is very busy.
- With Quick Look in front, the menu bar says Finder, not "Quickintosh".
- Cmd+Down opens the selected item in the Finder. It asked for a new name.
- Shortcuts that every Mac app has go to the app. Quickintosh had tools of its own on them: Cmd+Shift+R recorded
  the screen instead of reloading the page, Cmd+Shift+M switched the screen off, Cmd+Backslash changed the whole
  desktop, Cmd+D slid in an empty scratchpad that took the keyboard. The same goes for Cmd+E, U, Y and period, and
  Cmd+Shift+B, C, D, E, W, plus and minus. Recording is on Cmd+Shift+5, emoji on Ctrl+Cmd+Space, dark mode in
  Control Center, wallpaper in Settings.
- Cmd+D duplicates in the Finder, Cmd+Y is Quick Look, Cmd+Shift+W closes a window with all its tabs.
- The buttons of Quick Look keep their icons. They were empty from the second time it opened.
- The preview of window snapping waits for the desktop at login. It failed a few times, and on a slow start it
  would have given up.
- Search lists Finder once, not also as "Files"; it is found by both names.
- After the configuration is read again, windows are still known as snapped, zoomed or picture-in-picture, and
  shortcuts that were moved in Settings still work. Picture-in-picture gives a snapped window its place back.
- Cmd+Shift+[ and ], and Cmd+Option+Left and Right, change tabs. Cmd+Shift+G finds the previous match, Cmd+J and
  Cmd+Slash reach the app, and Cmd+Shift+V pastes without formatting in browsers.
- A chat that puts its next message into the notification it has already sent gets a banner and a sound again.
  Only the first message had them.
- A notification that a Focus lets through is heard, not only seen.
- Sound that is off stays off when headphones connect or a program changes the volume.
- A wrong Wi-Fi password no longer deletes the network that was saved.
- Undo on the desktop knows about files dropped on a folder, or dragged from it to the Trash of the Dock. It undid something older.
  A step that cannot be undone, because the file is gone, no longer blocks the ones before it.
- A copy that fails, on a full disk for example, leaves no half file behind.
- A folder that fans out of the Dock opens the file that was clicked, also after its files changed.
- "Until this evening" set after 20:00 lasts until the next evening. It lasted a minute. And the end of a Focus
  that was switched off earlier does not end the next one.
- The clock is right at once after sleep.
- Search: "100 Mb to MB" is bits to bytes, "2,5 * 4" is 10, a file with the exact name is found among many
  that contain it, and the clipboard history stays when TailClip does not answer for a moment.
- Automatic brightness does not take the dimmed screen of a laptop left alone for a choice, and keeps a very low
  level over a restart.
- Dimming, locking and sleep when idle start with the first login. The service gave up when it was faster than
  Hyprland.
- `update.sh` reports a failed health check and offers the way back; it ended without a word. `deploy.sh rollback`
  goes on past a file that was removed meanwhile. A deploy that left files out says so in its exit status.
- The assistant goes on after an action that was approved, declined or blocked, or left without an answer; the
  service refused every message after it. An edit keeps the blank lines and the last line end of the file, a
  loaded conversation is no longer sent twice, and Escape closes the window while it thinks. Dictation finds
  out the language by itself (it took everything for French) unless one is chosen.
- Return copies a negative result in Search too.
- A wallpaper chosen in Search is shown also when light, dark or this display had one of its own.
- Quick Look opens for an MP4 without a picture, like a voice message. There was only its sound.
- Recent Items opens files with "&" or an apostrophe in their name.
- In the emoji panel, typing goes on after the arrow keys, and Up leads back to the search field.
- `deploy.sh` runs on Linux only.
- When a new shell does not start, `deploy.sh` says so and the old files run again at once. It could report
  "restarted", because the old shell still answered, and the way back waited for the broken start.
- Cmd+click and Cmd+Shift+click reach the app, as Ctrl+click: a link opens in a new tab, a second file is added to
  the selection.
- The keyboard gets into Recent Items of the Apple menu (Right or Return, then Up, Down and Return), and Left and
  Right go through all the menus of the bar: the Apple menu, the one with the name of the app, and the others.
- Cmd+click adds an icon of the desktop to the selection.
- What the assistant says and is told about its tools is English; some of it was French. An error of its service
  names that service; it always named the same one.
- Settings > Search: the switches for actions such as "Clear Clipboard" work. They were for the French names. An action
  that was switched off stays off in another language.
- A wallpaper with "#" or "?" in its name is shown.
- The picture behind the lock screen is sharp. It was made for a smaller screen.
- The shell needs less memory: pictures are read at the size of the display, the wallpaper once instead of up to
  four times, and only the texts of the language in use are loaded.
- The assistant says what went wrong: a lost connection, an error in the middle of an answer, an empty answer, one
  that is too long, or a service that is silent for two minutes. It waited for ever or showed nothing. What was
  said until then stays, and "Stop" beside the dots ends an answer.
- Long conversations with the assistant are saved. Above 128 KB they were lost without a word. The oldest part of
  a very long one is no longer sent, and a conversation can go on with another service after a tool was used.
- The assistant's tools: a command can be stopped, ends after ten minutes, and may print any amount; a program that
  it leaves open no longer blocks the assistant; the assistant learns that a command failed. Large files can be written.
- A command that waits for your OK is shown exactly as it will run. HTML in it could hide a part of it.
- An answer of the assistant cannot load pictures from the internet, which would tell a server what was said.
- Keys of the assistant: a key that the keyring does not take is kept in the settings file instead of being lost, a
  key set in Settings works at once in the assistant, no key shows up in the list of processes or in an address,
  and a damaged settings file is set aside, not overwritten. Conversations and settings are readable by you only.
- The assistant knows the time and the app in front of each question; it had those of the moment the shell started.
- **A display arrangement saved in Settings while the lid was closed left the laptop without a picture** once the
  other display was unplugged. The panel under a closed lid is no longer saved as "off", and it is switched on
  when no other display is left. The saved arrangement also comes back when a display is plugged in again.
- Windows and displays: un-zooming a window or ending picture-in-picture after an unplug stays on the display that
  is left, windows come back at their real size when a display goes during Mission Control, a window sent to a Space
  of a smaller display fits there, and a snapped window that cannot get as small as its half stays on the screen.
- Clicks beside a desktop icon count as clicks on the desktop with a Shell Scale other than 100% too.
- Lock screen: a video or HEIC wallpaper shows its first picture, the message of Settings > Lock Screen is shown,
  and the switches for the player and the network do something. Settings no longer offers what hyprlock cannot do.
  Quickintosh's own lock screen is sharp on the largest display and has a background when the picture is missing.
- Text of notifications is never read as HTML. A picture in it would have been fetched from the internet, on the
  lock screen too. There, notifications show when they came, newest first; at most five banners are up at once; and
  an app learns that you clicked its notification.
- Clipboard history: cells of a spreadsheet are kept as text, not as a picture; pinned entries do not vanish with
  their age; a damaged state file no longer stops the history.
- Quick Look shows text in UTF-16 and Windows-1252, long texts that are not English, TypeScript files, and items of
  the Trash; a pipe no longer blocks it; and trimmed or rotated copies can be saved on a USB stick.
- The Dock keeps a change made while the one before was being saved, and an empty Dock stays empty.
- Search: a command typed after ">" that never ends or prints without end no longer fills the memory, and stops when
  you type on; a failed one says so. Deleted files are not listed, new and renamed ones are found sooner, and an
  excluded folder is left out at once. "3 × 4", "7 − 2" and "2e3*2" are sums, "5 GB to Mb" is right, and names with
  "#" or "%" get their preview.
- Settings: "Icon tint" colours the icons. Rows that did nothing are gone from the pages for the Dock, the menu
  bar and the screen capture.
- Lock screen: a picture is never made while the lock is waited for. With a broken or slow video as wallpaper, sleep
  could come before the lock.
- The approval of the assistant shows the whole path of a file. A long one was cut off without a sign.
- Assistant: `/chat load` of the open conversation keeps its newest messages, a deleted conversation does not come
  back, and a call that makes no sense, or a microphone that fails, does not end the conversation.
- Cmd+W closes Settings, Activity Monitor, About This Mac and Music. They got a shortcut that they do not know.
- Quick Look plays films named .ts, .mts and .m2ts on Arch, which takes those names for other kinds of files.
- Clicking a window in Mission Control only chooses it. The click also went to the app, and pressed whatever button was under the pointer.
- Mission Control ends when its last window is closed, minimized or hidden, and when Spotlight opens. It used to keep Escape for itself.
- A window sent to another display during Mission Control stays on that display.
- During Show Desktop, an app that opens on another display stays there and gets the keyboard.
- "Fill" on a maximized window makes it that size. It used to come out smaller.
- A snapped window that you resize with Cmd and the right mouse button no longer counts as snapped, so dragging it does not change its size.
- Cmd+Option+M still brings back the last minimized window after a setting was changed. It opened the shelf of all minimized windows.
- An app that was hidden and shows one of its windows itself comes back with all of them.
- The size of a window made small with Cmd+Option+P is not remembered as the app's own.
- The app switcher also works with a shortcut without Cmd. It used to stay open.
- A damaged glass settings file or a missing `active-shell` file no longer switches off all Mac shortcuts.
- Night Shift follows the schedule in Settings only. A second one switched it on at 20:30 and off at 7:00 whatever was set there.
- Quick notes: a note is saved while you type, also when Spotlight is restarted, and notes that cannot be read are not replaced by an empty page.
- The settings of True Tone and automatic brightness survive a crash in the middle of saving.
- A colour change that failed (Night Shift, True Tone) is tried again.
- An audio server that does not answer no longer pauses the music.
- The fan control goes on after a moment in which it could not get at the hardware.
- Changes of the sleep and lock times apply also after the settings folder was replaced.
- Spotlight keeps showing the open windows while the desktop is busy.
- Notes, tasks, alarms, reminders, timers, widgets, the Dock and all settings: a file with an error in it is kept beside the new one as `….broken` (the next one as `….broken-2`). It used to be replaced by an empty one at the next change.
- Tasks are kept in `~/.local/state/quickintosh/tasks.json`. They were in `~/.cache`, where "Clean up" offered to remove them together with the pinned clipboard entries; it leaves the shell's folder alone now.
- The Settings app and the shell no longer undo each other's changes to notifications, Focus, accessibility, Spaces and the other settings in `settings-preferences.json`.
- A settings file that cannot be read no longer leaves the screen without a desktop, and is not written over.
- The assistant replaces a file only once all of the new text is there, and keeps its permissions.
- "Lock at startup" applies to each session, not only to the first one after the computer started.
- The menus of the Dock, the desktop, the widgets and the menu bar icons can be used with the arrow keys, Return and Escape. A long menu scrolls along.
- The time of an alarm in Control Center can be changed: click it and type another one. "+" there was under the close button.
- "Other network…" in the Wi-Fi settings can be filled in without the mouse, and a half-typed password no longer disappears when the list of networks changes.
- Settings starts its background service again when that stops, instead of staying empty.
- The name of a long audio output stays inside its button in Control Center.
- File, song and network names with "<b>" and the like in them are shown as they are.
- While nothing happens the shell starts almost no programs: it asked for the location service every 2.5 seconds, for Ollama's models twice a minute and cleaned the clipboard history each minute.
- A window that is zoomed and then filled or snapped goes back to its own size. It kept the zoomed one for good.
- With the app switcher open, Cmd+Left and Cmd+Right choose an app, and Cmd+Escape closes it. They went to the app, and to the session menu.
- Spotlight: emoji, windows, snippets and clipboard entries have the best match first. `:star` and Return copied another emoji.
- Spotlight finds words anywhere in a copied text, not only in its first line, and Cmd+C on a clipboard entry copies all of it.
- Spotlight: a path typed in the clipboard, window or Force Quit list searches that list; a command that was dismissed no longer replaces the clipboard when it ends; a hidden app comes back with all of its windows; Backspace removes a whole emoji; a text too long for a QR code says so.
- The Settings app and the shell no longer undo each other's changes to the Dock, the menu bar, the wallpaper and everything else in `shell-config.json`, and a change made just before the shell ends is saved.
- One saved compositor option that is not valid any more no longer stops all the others at login. "Variable frame scheduling" and the shadow falloff work with this Hyprland.
- The wallpaper changes once each time, not twice, while Settings is open.
- Settings shows the ports of a sound output, and its error message goes away with the error.
- A login item or a file whose name or text is not UTF-8 no longer empties the list it is in.
- Tray: renaming works on USB sticks (FAT, exFAT); a folder copy that fails leaves no half folder behind; notes of a vault keep their permissions and line endings.
- "Tomorrow" and weekdays in a reminder are right also when the clocks change.
- Spotlight: a second command can run in the terminal while the first is still open, and emoji results are drawn here: their pictures came from a server, which was told what was searched for.
- "Open" on a banner closes that notification for the program too, and "Remind me later" works also when the program is gone.
- The alarm of the island's timer can be heard, and stops at once: its sound file does not exist, and it was tried again without a pause.
- A new lock screen picture under the old file name is shown, and old copies are removed.
- "Compress" on the desktop never replaces an archive that is there.
- An app with an emoji as first letter of its name has that emoji as its picture, not half of it.
- Files the assistant changes keep their tags and access lists.
- Escape in "Other network…" closes that sheet first, also with a search in Settings.
- An app whose window was closed while it was snapped or filled opens at its own size again, not at half a screen from then on. A zoomed window keeps its size through Picture in Picture.
- The remembered window sizes survive a full disk, and the places on an unplugged display a change of a shortcut.
- The low battery warnings come also after the laptop was charged and unplugged while it slept, even when it was charged only a little.
- Spotlight: "1h30 tea" is a timer of an hour and a half, very small results are not 0, and a window that cannot be small enough for its half stays on the screen.
- The buttons and switches of Control Center can be used from the keyboard: Tab goes from one to the next, Space or Return presses it, and Shift+F10 opens the Wi-Fi or Bluetooth list. A screen reader hears the name of each and whether it is on.
- Notifications can be reached with Tab too: Return opens one, and its buttons, which only showed under the pointer, show.
- A screen reader hears the names of the fields, choices, sliders and times in Settings.
- Moving a file or folder to the Trash that may not be moved no longer leaves copies there or deletes a part of the original.
- One file whose name is not UTF-8 no longer empties the lists of the Trash, the tray and the wallpapers, and Quick Look opens it.
- The tray stays readable when one of its folders cannot be read, never drops what is pinned or watched to make room, does not report every file of a watched folder it renamed as new, and archives files from before 1980.
- A damaged list of product keys is kept aside instead of written over, and two changes at once no longer lose one.
- Stopping a screen recording no longer freezes captures while a GIF is made. When the conversion fails or the shell is restarted, the video is kept where it can be seen, instead of in a hidden file.
- Screen recording no longer refuses to start because of a number left behind by a crash, and the microphone does not stay on when the recorder is missing.
- App menus follow quick switches between windows, and they, saved display arrangements and Quick Look's "Save" come back after their helper program has ended.
- A display that is plugged in gets its saved place also while Settings shows changes that were not applied.
- An alarm in the hour that comes twice in autumn rings once, one in the hour that is skipped in spring rings an hour later instead of never, and a snooze lasts its nine minutes on those nights.
- **Control Center by keyboard: Now Playing, Auto and True Tone, and the alarms.** Tab reaches the tile, its
  panel with the position, the volume and the output, and the switch and the delete button of each alarm, and a
  screen reader says what they are. They could only be clicked.
- **A capture with a mosaic or a blur drawn as a flat line could not be saved.** The editor closed after five
  seconds and the drawing was gone. Such a line is left out, and a picture that takes too long leaves the editor open.
- A drawn on capture is as large as one without drawings on a display with a scale like 1.5. It was made larger.
- In the capture editor, Cmd+C copies the text or the colour that is shown, not the picture behind it. A click on a
  drawing no longer throws away what Redo would bring back, and an old result no longer covers a picture opened to edit.
- A recording is a video again after a GIF was recorded once. Its clock stops when the recording does and says
  "Saving…" while a GIF is made.
- **Two alarms at the same time both ring.** The second was switched off without a sound.
- **A timer that ends while the shell restarts rings afterwards**, if that was less than an hour ago. It just went.
- **A note of the vault stays as it was written.** Rich text joined its lines, put a backslash before a tag and broke
  long lines, and took bullets under a number out of their list. A note that it would change opens as text. What was typed and not saved is still there
  after the tray was closed, and a note that cannot be opened no longer stops the typing in the one before from being saved.
- Renaming on the desktop goes on when a new file arrives. The name began anew, and the rest was typed over it.
- Without a Desktop folder the desktop showed the home folder. The folder is made.
- The last words typed in the settings of a widget are saved when they are closed with Escape or Done.
- The quick task of the calendar can be typed while the calendar loads.
- The tray can pin, rename, copy and open files whose name is not UTF-8.
- A mirrored display is saved as one. Hyprland tells the number of the other display, and it was taken for a name.
- The Dock goes on noticing new files after the disk was full once or its list of recent files was damaged.
- The copies of the themes from before each change of wallpaper: the first and the newest four stay. All did.
- A wallpaper video that is being made stops with the shell and leaves no half file.
- Duplicate in Finder leaves no half copy when it fails or is stopped. `ssh-authorize-key` with several keys adds the
  new ones when one of them is known already, and nothing when a line is no key.
- Spotlight: notes that are not UTF-8 are not opened, as saving would damage them. With a mistake in `config.json`
  a question is not sent to another AI service than the chosen one. A command that takes too long is
  asked to end first. Of two timers that end together only the chosen one is cancelled. Two
  downloads from TailClip with the same name no longer mix.
- A timer that is ringing when the shell restarts goes on ringing, without a second notification or command. One that was silenced stays silent, and the time it may ring goes on meanwhile.
- Obsidian notes: a line break made with Shift+Return stays also after a long line, and a `#tag` is saved without a backslash in front.
- Moving a folder to another drive also works with a read-only folder in it. When the original cannot be removed, it says so, and Undo takes the copy away.
- One file that fails no longer stops the others in a paste, drop, duplicate or Trash. After Cut and Paste only that one is still cut.
- A copy has its real name only when it is complete: a restart of the shell in the middle leaves no cut-off file behind.
- Duplicating a link makes another link, also of a broken one. A named pipe on the desktop no longer stops all file operations.
- An Undo that is not allowed no longer blocks the older ones: it is given up the second time.
- Quick Look: the next file replaces the one before at once, so that its error does not stay and its sound does not go on. Big archives show what was found in two seconds and no longer hold up other previews.
- Quick Look: long Word documents show their beginning, turning a CMYK picture works, and trimming works with a cover picture, which music keeps.
- A broken link in the Trash is listed.
- Calculator: programmer mode keeps all 64 bits and divides whole numbers. `=` pressed again repeats the last operation outside brackets, and `07` is 7.
- Turning Cooler Boost off brings back the mode from before, with its power limits. After a restart the energy mode shown is the one in force.
- Search: a generated password stays out of the clipboard history and the message. Small amounts of money show two digits (`1 krw to usd`), powers can have big exponents (`1.01^1000`), and Force Quit also lists programs whose name the system cut inside a letter.
- Focus: a profile can be edited while a schedule has another one in force. Before, the change went to that one.
- A notification shown in the island keeps its buttons in Notification Center. The island shelf shows `&` instead of `&amp;`, and leaves no gap for a picture that is gone.
- Tasks widget: a half-typed task is added when the panel closes. Escape still discards it.
- Settings: Wi-Fi networks, Bluetooth devices, folders excluded from search, lock screen clock styles and the apps in Activity work with the keyboard and a screen reader.
- The very first session after installing: what is changed in Settings (Focus, notifications, privacy dots and more) reaches the desktop right away, not only after a restart.
- Calculator, programmer mode: a result below zero is one whole word in every step, so `5 − 7 = >> 1` and dividing it give what the display says.
- Trash: what was thrown away on other drives counts too, shows in the Trash stack with its old place, and can be put back. Before, "Empty Trash" deleted it without it ever having been shown.
- The Dock works from the keyboard: Control-F3, then the arrow keys, Return, Up for the menu, a letter to jump, Escape to leave.
- Quick Look: the arrow keys, Home, End, Page Up and Page Down move along the index sheet, Return opens the chosen file, Escape goes back; Control-Return shows the sheet. Return held down no longer opens a file in its application.
- Wi-Fi: the button beside the password says "Join", not "Attach".
- Displays: a zoomed window keeps the way back to its real size when its display goes away and returns. One that was maximized or full screen when its display was unplugged keeps the place you gave it since, and cannot end up outside the screen. Reloading the settings with the lid closed leaves the built-in display off.
- Mission Control: the windows of a removed Space stay on their display, and it closes when its display is unplugged.
- Menu bar: the pop-up of a Bluetooth device opens under its icon instead of half outside the screen, and shows the battery. The volume and battery menus work from the keyboard. The menu of a plug-in stays on the chosen row when its rows arrive late, takes Space, and says so when it has nothing to show.
- Settings: a switch goes back when the change did not work, and so does a name that was refused.
- Calendar: events for a synchronized calendar are saved at a time that other devices understand (the zone was written as "CEST"). Events with a duration instead of an end can be changed.
- On a first start, the colors of the wallpaper and the older keyboard profile apply at once, not after a restart.
- Caps Lock shows for a keyboard plugged in later, the quote of the day changes every day, the sound at the end of a timer plays once, a half-typed note is kept when its widget goes, and file names with `<b>` in them show as they are.

### Added

- `tools/update-quickintosh.sh` brings the installed Quickintosh to the release this project is made for,
  without its installer, which upgrades the whole system and stops at files that were changed.

### Not tested

- On the laptop: the last five passes never ran there. The Dock's keyboard, windows, Spotlight and the
  menus ran on real Hyprland on GitHub.
- A real second display, real Bluetooth, and Put Back for a file in the Trash of another drive.

## 0.7.14 - 2026-12-25

The menus of an app in the menu bar.

### Fixed

- **Hide in the menu of an app gives the keyboard to the next app.** The hidden app kept it, and what
  was typed went there.

### Added

- The Edit menu of an app that Quickintosh does not know has Undo, Redo and Cut. It had Copy, Paste
  and Select All only.
- The check on GitHub uses the menus of an app with the keyboard.

### Not tested

- On the laptop itself.

## 0.7.13 - 2026-12-25

Emoji go into the text, and nothing else happens to it.

### Fixed

- **Cmd+Q in the emoji picker does not quit the app behind it.** The shortcuts did not know that the
  picker had the keyboard, so Cmd+Q, Cmd+W and Cmd+A were for the window.
- **Letters typed right after Cmd+Ctrl+Space search for the emoji.** They went into the text.
- **What was copied is still there after an emoji.** The emoji is pasted, and a second later the
  clipboard is what it was: text, a picture or files. Formatted text comes back without its format. A
  password from a password manager does not come back, because it would end up in the history.

- **Fast typing in Spotlight no longer repeats a letter.** While the first answers were drawn, a key
  that was let go could count as held: "blue" became "blllllue", and Return opened nothing. A held
  letter does not repeat now in Spotlight, the clipboard history and the emoji search.

### Added

- The check on GitHub writes text with emoji and with the clipboard history.

### Not tested

- On the laptop itself.

## 0.7.12 - 2026-12-25

Screenshots as on a Mac.

### Changed

- **Cmd+Shift+3 saves a file on the desktop.** It is copied too, as before. The setting for saving is
  off when Quickintosh is new, and then there was no file. That setting still counts for the
  screenshot menu and Print.
- **Cmd+Shift+4 takes the area when the mouse is let go**, and a click takes the window under it. It
  is saved and copied. Before, it waited in the editor for Return.
- **Cmd+Shift+5 opens the screenshot menu**, with the arrows, text, recording and the rest.
- "Screenshot Fullscreen" in Tinycast saves a file, as it says there.

### Added

- Cmd+Ctrl+Shift+3 and Cmd+Ctrl+Shift+4 copy without a file.
- The check on GitHub takes screenshots and looks at the files and the clipboard.

### Fixed

- Spotlight sometimes left an app that was running behind the other window. It looks now whether the
  app came to the front, and asks again.

### Not tested

- On the laptop itself, and with more than one display.

## 0.7.11 - 2026-12-25

Spotlight keeps up with fast typing.

### Fixed

- **Typing right after the shortcut reaches Spotlight.** The first letters went to the window behind
  it, Spotlight searched for the rest, and Return could open another app than the one typed. Now the
  letters wait until Spotlight is there. Tinycast (Cmd+Space) gets the same.
- **An app that is running comes to the front.** Choosing it in Spotlight started it a second time.
- **The shortcut closes Spotlight when it is open.** It cleared the search and stayed.

### Added

- Cmd+Return on a file shows it in Finder.
- The check on GitHub searches, starts apps and opens files with the keyboard.
- The QML check finds a handler that is set twice in one object, which keeps a file from loading.

### Not tested

- On the laptop itself. Tinycast is not in the check on GitHub, so fast typing after Cmd+Space has
  only run against a stand-in for Hyprland.

## 0.7.10 - 2026-12-25

The desktop works like Finder.

### Fixed

- **Cmd shortcuts reach the files on the desktop.** After a click on a file, Cmd+C, Cmd+V, Cmd+Z,
  Cmd+Delete, Cmd+I and Cmd+Shift+N went to the window behind it, and Cmd+Q quit that app. Now they
  are for the files, Cmd+Down opens them, Cmd+N opens Finder, and the window behind gets nothing.
- **A click on a file always gives the desktop the keyboard.** It did not when the file was still
  selected from before, or when no window had been open yet.
- **Compress makes one zip, with a name that is free.** It made one `.tar.gz` for each file and wrote
  over an archive that had the name already. Several files become `Archive.zip`, and Cmd+Z takes the
  archive away.
- **Get Info opens above the windows.** One in the middle of the display covered it.
- After a menu of the desktop, the keyboard stays with the desktop. It went to the window behind.
- Paste without files on the clipboard does nothing. It showed an error of `wl-paste`.

### Added

- The arrow keys go from file to file on the desktop, with Shift they add to the selection, and
  typing a name selects that file.
- The check on GitHub does all of this with the keyboard and the mouse, with a window behind.

### Known

- Escape while the pointer is on the card of Get Info gives the keyboard to the window behind.
- A click on the desktop in the first moment after a window opened may not count.

### Not tested

- On the laptop itself.

## 0.7.9 - 2026-12-25

### Fixed

- **The island shows the device that connected.** A mouse came with headphones while the AirPods
  were connected: the picture was the one of the other device. A device without a picture of its
  own, like a mouse, now has the Bluetooth sign.

### Added

- The check on GitHub joins a Wi-Fi network from the menu: with a wrong password, which must be
  asked for again and leave nothing behind, with the right one, and back to the network before.
- It also clicks a notification, a button of one, and clears them in Notification Center, and
  looks whether the app that sent it is told.
- `tools/hypr-rig/nm_mock.py`: a NetworkManager for the check that refuses wrong passwords the
  way the real one does.

### Not tested

- On the laptop itself. No real network was joined.

## 0.7.8 - 2026-12-25

### Fixed

- **The desktop no longer takes the keyboard when the pointer passes over it.** It took it from
  the window you were typing in, and Delete then put the files selected on the desktop in the
  Trash. Now it has the keyboard only after a click on it, and a click on the window gives it
  back, which it did not when that window was the one in use before.
- **A window that opens gets the keyboard.** With the pointer over the wallpaper it did not: an
  app opened, and what you typed went nowhere until you clicked it. Cmd+Tab and the snapping
  shortcuts then worked on the window behind. The same goes for an app started from Spotlight
  while that is still closing.
- **A closed panel no longer counts as open.** Our window code could go on thinking that one was,
  until the next one opened or closed. Meanwhile it did not give the keyboard back to a window,
  and ignored a click on the wallpaper and a double click on a title bar.
- **Shortcuts no longer end up in the password of the lock screen.** Cmd+Q there typed a "q",
  and the password after it was wrong, which counts as a failed attempt.
- **Cmd+Option+Space opens Spotlight.** No shortcut did: it was on Cmd+P, which prints.
  Settings, Keyboard Shortcuts can change it.
- Your Bluetooth devices are in the order of their names, in the menu and in Settings. They
  could trade places each time the menu opened.

### Added

- The check on GitHub now uses the controls and asks the system whether it worked: switching to
  the AirPods, the volume in the Sound menu and in Control Center, connecting a mouse, Bluetooth,
  Wi-Fi and Do Not Disturb off and on. It opens windows with the pointer in four places, types
  into them, and presses Delete with a file selected on the desktop.
- `tools/release.sh` waits when GitHub does not answer, instead of taking that for a failed check.

### Not tested

- On the laptop itself. Starting an app from Spotlight was not part of the check.

## 0.7.7 - 2026-12-25

### Fixed

- **Mute shows as muted.** Pressing the mute key left the island as it was, green and with the
  old volume, because of an error in Quickintosh. It now shows a crossed-out speaker in red. The
  same goes for muting the microphone.
- **Settings, Wi-Fi knows your network at once.** It said "Not connected" and "No networks
  found" until a scan was over, which can take seconds. It now starts with what NetworkManager
  already knows, and says "Scanning…" while there is nothing to show yet.
- "Wi-Fi Settings…", "Bluetooth Settings…" and "Ethernet Settings…" at the end of their menus
  are no longer grey, as if they could not be clicked. They now look like the ones for Sound
  and Battery.

### Added

- The check on GitHub now has a stand-in for the laptop: Wi-Fi with four networks, Bluetooth
  headphones and a mouse, a battery, and real sound with two outputs and a microphone. It
  presses the volume and mute keys and checks the sound itself, opens the Wi-Fi, Bluetooth and
  battery menus, and no longer lets a page of Settings off that says a service is missing.

### Not tested

- On the laptop itself. The unmuted and muted island was seen in the check on GitHub; the
  microphone's was not.

## 0.7.6 - 2026-12-25

### Fixed

- **The emoji picker follows the light look.** It was always dark. Its window for giving an emoji
  a search label had white text on a light background there.
- The message in a notification banner has the full text color, as in Notification Center and on
  a Mac. It was grey, and faint on glass.

### Added

- The check on GitHub also opens the menus of the menu bar, Notification Center from the clock,
  and the right-button menus of the desktop and the Dock, in Light and Dark, closes each with
  Escape, and takes pictures of them and of a notification.

### Not tested

- On the laptop itself.

## 0.7.5 - 2026-12-25

### Fixed

- **Text on glass stays readable over bright windows.** With the look the shell is installed
  with (neither Light nor Dark chosen), the glass of the panels was completely clear, and their
  white text vanished over a white window: the names of apps, the labels in Control Center.
  The glass is now 35 % darker there. The Dock stays clear, Light and Dark are as before, and
  an amount set in Settings, Appearance still counts.
- The assistant's "Ask AI…" was dark grey on dark glass.

### Added

- The check on GitHub now draws the real glass (HyprGlass, with Quickintosh's changes) over a
  wallpaper, and opens every panel in all three looks. It also checks that the menu bar picks
  white text on a dark wallpaper, whatever the look.

### Not tested

- On the laptop itself.

## 0.7.4 - 2026-12-25

### Fixed

- **Buttons in Settings can be read.** One that is not available was dark blue on dark blue;
  now it is grey. The others have white text on blue, as on a Mac, instead of black.
  Increase Contrast still picks black or white, whichever reads best.

### Added

- The check of the whole desktop on GitHub (`tools/hypr-rig/`) now also covers
  - locking: Ctrl+Cmd+Q, a wrong and the right password, four locks at once, hyprlock killed
    or broken, and dimming, locking, display off and sleep when nobody is there, with power
    connected and with Caffeine;
  - all 53 pages of Settings, Mission Control, full screen, and the genie effect into the Dock;
  - X11 apps;
  - glass, icons and effects, which were not drawn before.

  Apart from the buttons, it found nothing wrong.

### Not tested

- All of it on the laptop itself: fingerprints, the lid, real sleep, the real graphics cards.

## 0.7.3 - 2026-12-25

**Rebuild the Hyprland plugin with this one: `tools/deploy.sh plugin`, then log out and
in.** `tools/update.sh` does not do that for you.

### Fixed

- **The whole shell could disappear when a window closed.** Its glass takes pictures of the
  windows behind an open panel. When one closed at that moment, Hyprland answered the
  request for the next picture with nothing at all, and then disconnected the shell for
  mentioning it. The plugin now gives the answer Hyprland leaves out. Plugin 1.3.5.
- **Escape closes Control Center and Notification Center.** The menu for widgets, never
  opened, took the key.
- Escape closes Apps when it was opened from the Dock or with its shortcut, as on a Mac,
  instead of going to the Spotlight field. With something typed, it clears that first.

### Added

- GitHub now runs the whole shell inside a real Hyprland for every push as well
  (`tools/hypr-rig/`, `shell`): every panel opened and closed with Escape, all shortcuts
  known, minimizing and the Dock, Cmd+Tab, snapping below the real menu bar, a second
  display, windows closing behind glass, and that no shortcut gets past the lock screen.

### Not tested

- All of it on the laptop itself, and glass drawn by a real graphics card.

## 0.7.2 - 2026-12-24

**Rebuild the Hyprland plugin with this one: `tools/deploy.sh plugin`, then log out and
in.** `tools/update.sh` does not do that for you.

### Fixed

- **The plugin could crash Hyprland, and the session with it, when a window opened.** It
  gave back one reference too many to the window it placed. All earlier versions of the
  plugin have this; whether it shows depends on how Hyprland was compiled. With today's
  Arch package it crashed on the first window. Plugin 1.3.4.
- When the shell's launcher did not answer while the config was loading (missing, broken,
  being updated), the config stopped there: 3 shortcuts were left, and no window handling.
  Now everything loads.

### Added

- GitHub runs the Hyprland config and the plugin in a real Hyprland for every push, with a
  virtual display, keyboard and mouse (`tools/hypr-rig/`): minimizing, hiding, Cmd+Tab,
  snapping, dragging against the menu bar, Expose, Show Desktop, zooming, Cmd+Q,
  unplugging a display and plugging it in again, reloading. Once a week it does so with
  the newest Arch packages, to say when Hyprland has moved on from the plugin.
- `tools/release.sh` waits for that check as well.

### Not tested

- The plugin on the laptop itself.

## 0.7.1 - 2026-12-24

### Fixed

- **The sound of a notification.** The default one, "Rebound", was stored in a form of
  WAV that the shell's player cannot read, so notifications were silent unless another
  sound was chosen. The alarm had the same form and was converted too; the sound data
  itself is unchanged.
- The Action Ring shortcut uses the form of the command that does not depend on
  upstream's wrapper translating it.

### Added

- GitHub starts the real shell for every push, with two displays and next to upstream's
  own: it opens the panels, types into Spotlight, sends a notification, unplugs a
  display and locks (`tools/shell-rig/`). It fails when the shell does not start or our
  files bring errors that upstream alone does not have. Once a week it does the same
  with the newest Quickintosh, to say early that the overlay needs a port.
- `tools/release.sh` waits for that check as well before it publishes.

### Not tested

- How the sound plays on the laptop. That the old file was refused and the new one is
  read was checked in the running shell.

## 0.7.0 - 2026-12-24

For the Quickintosh of 2026-12-23. **Update Quickintosh first, then run
`tools/update.sh`.** With an older Quickintosh nothing is installed; stay on 0.6.2.

### Changed

- **The shell files are ported to the Quickintosh of 2026-12-23**, with what is new
  there: Stage Manager, the workspace overview, Gaming Mode, the new Control Center
  tiles and player, the desktop grid, and the Dock's menus.
- `deploy.sh` builds the live shell directory anew when it belongs to an older
  Quickintosh than the installed one. The old directory is kept whole in the backup;
  `rollback` brings it back, and so does a shell that does not start.
- Cmd+Tab shows one entry per window, as upstream does now.
- The Dock opens "Open at Login" apps itself. The list the older Dock left behind is
  no longer read, so apps taken off it stay closed.
- The app menus of the menu bar icons have glass.

### Added

- `hypr/macos-shell-bridge.lua`: minimize, restore, zoom and "go to this window" from
  the Dock, the switcher, the green button and Finder use the same code as the
  shortcuts and title bars. The green button zooms a window and gives it its old frame
  back. A shortcut changed in Settings applies at once.
- Stage Manager, Gaming Mode and Gaming Overlay are in the shortcut list in Settings,
  without a shortcut until you choose one.

### Fixed

- **Edge snapping with a second display.** A layer that the shell keeps on displays
  without desktop icons counted as an open panel, and an open panel turns off
  snapping, title bar double-clicks and wallpaper clicks. The same happened while the
  island showed music and during a screen recording.
- Store paths of a package whose version changed in Quickintosh are found again
  (before, the file that names it was left out of the deploy).

### Not tested

- Anything of this on the laptop. The shell was started on two displays in a
  container, with every panel opened; the switch to the new directory and back was
  run there with the real files. The glass, unlocking, the Dock's Genie, and the new
  window requests inside a real Hyprland could not be checked there.

## 0.6.2 - 2026-12-24

### Fixed

- The menu under the name of Activity Monitor in the menu bar opens again. It used
  a JavaScript method that Qt does not have, which only shows when it is called.

### Added

- `lint-qml.py` reports JavaScript that Qt's engine lacks (`flatMap`, `replaceAll`,
  `Object.fromEntries`, `||=` and others), in QML and in the libraries beside it.

### Not tested

- The menu itself on the laptop. That the method is missing, and that its
  replacement works, was checked in Quickshell 0.3.2 with Qt 6.12.

## 0.6.1 - 2026-12-24

### Fixed

- **Joining a Wi-Fi network with a password.** The Wi-Fi panel hid the password
  field before it read it, and the field empties itself when hidden, so an empty
  password was sent and the network could not be joined. In every version since
  the panel started clearing the field (before 0.1.0). Networks that were already
  saved were not affected.

### Not tested

- Joining a real network on the laptop. The order of the two steps was checked
  in a running Quickshell.

## 0.6.0 - 2026-12-24

No deploy onto a Quickintosh it does not fit.

### Added

- `tools/check-overlay-fit.py` compares our shell files with the Quickintosh they
  are laid over and lists what would keep the shell from starting: types and
  modules that are gone or renamed. `deploy.sh` runs it first and leaves the shell
  as it is when something does not fit; `preflight.sh` reports it.
- `preflight.sh` also says when Quickintosh was updated to a version the overlay
  was not made for.

### Known problem

- **The overlay does not work on the Quickintosh of 2026-12-23** (`9c4cdfa`): the
  shell does not start with it, checked by running it. Upstream reorganised its
  sources that day. It works on the version it was made for (before 2026-12-17).
  Do not update Quickintosh on the laptop until a release says it is supported.

### Fixed

- `deploy.sh overlay` no longer copies Python cache files.

### Not tested

- Not run on the laptop. The check gave the right answer for both versions of
  Quickintosh named above.

## 0.5.0 - 2026-12-24

You decide how often the camera looks at the light.

### Added

- Settings > Displays > Check the light: every minute, every few minutes (as
  before), every 10 minutes, or only after unlocking. The camera is the light
  sensor for True Tone and automatic brightness, and its light blinks at every
  look. With the last choice it never does so by itself while you work; "Adapt
  Now" still works.

### Not tested

- Not run on the laptop. The daemon's timing has unit tests, and the Settings page
  was opened in Quickshell; no real camera was involved.

## 0.4.0 - 2026-12-24

One command to update the laptop.

### Added

- `tools/update.sh` fetches the newest release, checks the machine, installs it
  and prints what is new. It compares the health check from before and after, so
  only problems the update caused count, and says how to go back. It also says
  when the plugin or the files under `/etc` changed, which it does not install.
  `--check` only looks.

### Not tested

- Not run on the laptop. The script ran with real git repositories and stand-ins
  for the deploy and the health check.

## 0.3.0 - 2026-12-24

Automatic locking you can set, on battery and on the power adapter.

### Added

- Settings > Lock Screen > Automatic Locking now has the times for battery (dim,
  lock, sleep) and for the power adapter (lock, sleep). Before, the battery times
  were fixed, and the page said "off" while the laptop did lock after 5 minutes.
- Locking on the power adapter also turns the display off, waits for calls, and
  works when the shell is not running. It is still off unless you turn it on.
  A change takes effect at once.

### Changed

- "Lock Automatically When Idle" is about the power adapter only. If you had it
  on, battery now follows its own time (5 minutes unless changed).

### Not tested

- Not run on the laptop. The idle service was tried against a live Wayland
  compositor with a made-up power adapter, the Settings page in Quickshell.

## 0.2.0 - 2026-12-24

A deploy that breaks something repairs it by itself.

### Added

- If the shell does not start with the new files, `deploy.sh` puts the previous
  ones back, starts the shell again and prints Quickshell's reason. Before, it
  left you without a menu bar and Dock. A shell that runs but is slow to answer
  is only reported.
- The same for a daemon that does not stay up: it goes back to its previous
  version.

### Fixed

- `deploy.sh` waited for the shell only over SSH. From a terminal in the session
  it now also checks that the shell came back.
- `quickintosh-idled` was reported as restarted even when it crashed at once.

### Not tested

- Not run on the laptop. That Quickshell exits when a config does not load was
  checked with Quickshell 0.3.1; the restart itself with stand-in programs.

## 0.1.0 - 2026-12-24

The first numbered release. It holds everything up to now, and makes a deploy
something you can take back.

### Added

- `tools/deploy.sh rollback` undoes the last deploy: replaced files come back,
  added files go, and the shell, Hyprland or daemons they belong to restart.
  `rollback STAMP` goes back several deploys at once, and a second `rollback`
  undoes the first. If a saved copy is missing, nothing is changed.
- `tools/deploy.sh history` lists the deploys, `tools/deploy.sh version` says
  which release is installed. `smoke-live.sh` and Settings > About show it too.
- Every push is checked on GitHub: the offline suite, and a build and test of the
  Rust daemons and the auth dialogs on current Arch Linux.
- `VERSION`, this changelog, and `tools/release.sh`.
- The offline suite runs its groups and Python tests side by side.

### Fixed

- Two deploys within one second no longer share a backup directory, where the
  second overwrote the copies of the first.

### Not tested

- None of the changes since 2026-12-17 have run on the laptop. Deploys made
  before this release have no record to roll back from. `rollback` does not
  cover the root-only files of `system/apply-root-fixes.sh`, which keeps its own
  backups, or preferences that a deploy created because they were missing.
