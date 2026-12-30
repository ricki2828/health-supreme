# Privacy — Health Supreme

_Last updated: December 27, 2026_

Health Supreme is a personal fork of the open-source OpenStrap Edge app. It is
not affiliated with, sponsored by, or endorsed by WHOOP, Inc.

## The short version

- No cloud features: no account, no analytics, no crash reporting, no issue
  reports, no database upload, no AI coach.
- Your health data is stored on your phone. The only server the app uploads it
  to is `companion.taiaroa.xyz`, the maintainer's own, and only after you link
  it. The address is fixed when the app is built.

## The server (off until you link it)

Linking goes through Telegram. Once linked, the app sends to the server:

- for each night: the date, resting heart rate, HRV, sleep duration, the middle
  of the sleep window, and how much of the window the strap covered;
- steps for finished days;
- workouts you record live, and ones the strap detects and you accept (start,
  end, type, average heart rate, strain). Turn this off with **Send workouts**. Private
  sessions are not sent. Deleting one on the phone, or marking it private,
  deletes it on the server. The server takes changes only for the last 35 days;
- activities you add, and hockey sessions you confirm;
- your daily check-in answers;
- today's Progress score (0 to 100, or none yet), how many of its parts it was
  made from, the formula's version and when it was worked out. Not the parts'
  values;
- when you switch on **Send to my desk deck** (off by default): one figure per
  local day for recovery (0 to 100, for today only after the night settles),
  strain (0 to 21) with today's low and high strain target, weight (kg) and
  body fat (%), plus when each figure was measured or worked out. Recovery and
  strain cover up to 183 days back (about 6 months) and include only days this
  app measured itself (imported and partial days are left out). Weight and body
  fat come from Health Connect (last 30 days by default, or up to 183 days back
  on Android when you allow older Health Connect history, once read permission
  is granted, excluding readings this app wrote and other people's weighings)
  and any paired scale (up to 183 days back). Turning **Send to my desk deck**
  off deletes those figures from the server.

Nights from before you linked are sent only if you say yes when asked (at most
35); workouts from before you linked are never sent. Switching on **Send to my
desk deck** sends up to 183 days of daily recovery, strain and paired-scale
weight, and up to 30 days of weight and body fat from Health Connect (or up to
183 days on Android if you allow older Health Connect history). The app
reads back your Health Age, and the check-in data and week plan your other apps
shared with the same server.

**Switch off** stops the sending and ends the link. Everything already on your
server stays there, private to you. **Delete from server** is a separate button:
after a confirmation it deletes what only this app sent and ends the link.
Check-in answers, Health Age history and imported WHOOP history are shared with
your other apps and stay; delete those in Run Supreme (Settings, Companion).

## Other requests the app can make

Each is off or only happens when you do something:

- **Weather and air** (Profile › Connected apps, off by default): opening the
  summary of an outdoor workout sends its start point, rounded to about 11 km,
  to Open-Meteo (open-meteo.com).
- **Map background when sharing a route** (off by default): map tiles for the
  area of the route are fetched from tile.openstreetmap.org.
- **Links you tap** (notices, exercise sources, strap help pages, Strava's
  upload page) open in your browser.

Any request shows the receiving service your IP address.

## On your phone

- Android cloud backup and device-to-device transfer are switched off.
- **Health Connect** (optional): daily values can be written to it, and an import
  you start can read from it. Once you have allowed workout access, workouts are
  also read from it in the background, up to hourly (switch on the Workouts
  screen). What is read stays on the phone, except weight and body fat from the
  last 30 days (or up to 183 days on Android if you allow older Health Connect
  history) when **Send to my desk deck** is switched on (sent to your
  linked server as one figure per day, excluding readings this app wrote and
  other people's weighings). With that switch on, weight and body fat are read
  about every 10 minutes while your band is connected, also in the background.
- **Daybook** notes are kept in their own file on the phone. On Android they are not
  backed up; they are never exported or sent anywhere. Reset all data deletes them.
- **Location** is read while you record a workout, and routes stay on the phone.
- **Watch routes:** when you open a session your watch recorded with GPS, Android
  asks whether to share that one route. If you allow it, a copy is kept in its own
  file on the phone: not backed up, not exported, never sent. It is removed the
  next time the app starts after the imported workout is removed, and by Reset all
  data. Reset does not withdraw a permission you gave in Health Connect.
- **Notification access** (optional) is used to buzz your strap.
- **Broadcasts to other apps:** after every complete strap sync the app sends a
  "sync complete" broadcast (record count and time) that any app on this phone
  can receive. A "double tap" broadcast is sent only if you set that gesture.
- **Run Supreme and Gym Supreme** on the same phone tell the app when a session
  starts, ends, changes or is deleted (their app, the start and end time, an id).
  Only those two apps can: Android reports who is calling, and the app's name and
  signing certificate must match the ones this app lists. The times stay on the
  phone, are included in a backup, and are used to hide your strap's own copy of
  the same workout and to skip asking whether it was one. Nothing is sent.
- Exports and backup copies go only where you save or share them. A folder that
  syncs to a cloud service will upload what is put in it.

## Deleting your data

**Settings › Reset all data** first deletes what this app sent to the server
(and asks before continuing if the server cannot be reached), then wipes the
phone. After **Switch off** this app can no longer delete the server's copy:
link again and tap **Delete from server**, or use Run Supreme (Settings,
Companion). Uninstalling removes the data on the phone only. Delete Health Age
history from the app that shares it (Run Supreme) or from the server.
