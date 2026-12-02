# Caught Ya!

In-person party photo game. Flutter (Android, iPhone, web) + Supabase.

**Live test version:** https://melodious-basbousa-419bfb.netlify.app (sign up with any email
and a password of 8+ characters; a game needs 4+ players in the same place).

## Run

**Demo mode** (no backend; one phone vs simulated players):

```bash
flutter run -d chrome
```

**Online mode** against local Supabase (needs Docker Desktop running). First time only,
create the local cleanup secret and seed (both are git-ignored):

```bash
S=$(openssl rand -hex 24); printf 'CLEANUP_SECRET=%s\n' "$S" > supabase/.env; printf "select vault.create_secret('http://kong:8000/functions/v1/cleanup-photos', 'cleanup_url');\nselect vault.create_secret('%s', 'cleanup_secret');\n" "$S" > supabase/seed.sql
```

```bash
supabase start -x studio,imgproxy,vector,logflare,supavisor,postgres-meta
```

```bash
flutter run -d chrome --web-port 8765 --dart-define=SUPABASE_URL=http://127.0.0.1:54321 --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY from supabase status>
```

Add `--dart-define=TEST_MODE=true` to a release or web build to get **Continue as test
player** on the sign-in screen and test photos when there's no camera (debug builds always
have both).

Fill a room from one device with bot players:

```bash
SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_PUBLISHABLE_KEY=<key> dart run tool/bots.dart <ROOM_CODE> 3
```

Or let a bot host a room that runs itself (prints the code; moves on every 8 s), and join it
as the 4th player to watch a whole session through to the album:

```bash
SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_PUBLISHABLE_KEY=<key> dart run tool/bots.dart host 3 8
```

Or add bots to one of your groups (the invite code is on the group screen). They join the
group, then join its next game as soon as a member starts one:

```bash
SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_PUBLISHABLE_KEY=<key> dart run tool/bots.dart group <INVITE_CODE> 3
```

## Accounts and groups

- **Email and password.** Everyone signs in before playing (**New here? Create an account**
  on the sign-in screen; passwords need 8+ characters). Email confirmation is off on the
  hosted project, because Supabase's built-in email only sends a few emails an hour. There's
  no "Forgot password" yet: reset or delete the user in Supabase → Authentication → Users.
  Debug and `TEST_MODE` builds also offer **Continue as test player** (an anonymous login).
- **Profile:** name and selfie, set once after the first sign-in and editable from the
  avatar on the home screen. Each room still gets its own copy of the selfie, so the room
  photo rules and cleanup are unchanged. Profile selfies live in the private `profiles`
  bucket and are visible only to people who share a group or a room with you.
- **Groups:** a named crew with an 8-letter invite code, link and QR. Any member can
  **Start a game**; the others see "Game on!" straight away (realtime on `groups`) and
  join with one tap. A group has one game at a time; when it finishes the group is free
  again. If the owner leaves, the longest-standing member takes over; the last one out
  deletes the group.
- Joining a room or group from a link while signed out goes through sign-in and profile
  setup, then back to the link.

Tables, policies and RPCs: `supabase/migrations/20261120000000_profiles_groups.sql` and
`20261120000100_group_game_status.sql`.

## Tests

```bash
flutter test
```

`test/backend_test.dart` also runs when `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` are set:
guest clients play rounds through the RPCs (scores checked against the Dart engine) and
photo privacy is checked. The cleanup test also needs `SUPABASE_SECRET_KEY` (from
`supabase status`) and `CLEANUP_SECRET` (from `supabase/.env`).

## How it fits together

| Path | What |
|---|---|
| `lib/game/rules.dart`, `scoring.dart` | The rules as pure Dart. The spec for the SQL (tests in `test/`) |
| `lib/game/session_controller.dart` | Screen state. Online: sends events, re-reads on every change. Demo: runs locally |
| `lib/data/room_repository.dart` | All Supabase calls (RPCs, reads, realtime) |
| `supabase/migrations/…_temporary_rooms.sql` | Tables, row-level security, join/snap/lock-in/vote RPCs with server deadlines |
| `supabase/migrations/…_phase_machine.sql` | `advance_phase`: round order, timers, author pick, roles, scoring, pause |
| `supabase/migrations/…_photos.sql` | Storage rules for selfies and snap photos, photo RPCs |
| `lib/media/photo.dart` | Resize to 1280 px JPEG; labelled test images for bots/debug |
| `supabase/migrations/…_photo_cleanup.sql` | What to delete and when; pg_cron schedule |
| `supabase/functions/cleanup-photos/` | Deletes the files through the Storage API, then expired rooms |
| `supabase/migrations/…_album.sql` | Session titles (Ghost, Fall Guy, Mastermind, Photo of the Night) |
| `lib/game/album.dart`, `lib/features/play/final_screen.dart` | Album model and the final screen |
| `lib/media/album_export.dart` | Renders the cover and photo cards, shares or zips them |
| `tool/bots.dart` | Bot players for testing (they upload selfies and photos too) |

The server owns every deadline. Any phone whose countdown runs out calls
`advance_phase(room, expected_phase)`; duplicates are no-ops. The host can skip timers.
Secrets (roles, answers, lock-ins, the author) are hidden by row-level security until the reveal.

## Photos

Selfies and snaps are taken with the in-app camera, shrunk to 1280 px JPEG on the phone, and
stored privately at `<room>/selfies/<player>.jpg` and `<room>/<snap>.jpg`. A snap's photo is
readable exactly when its row is: by the snapper during the hunt, by the room after the reveal.
The person in a photo (or its snapper) can remove it at the reveal; the file is deleted.

Debug builds with no camera (desktop browser, simulator) use a labelled test image so the
whole flow can be tested. Release builds ask for camera access instead.

## Photo cleanup

| When | What is deleted |
|---|---|
| Session ends | Selfie and every snap of a 16/17-year-old (R27), within seconds |
| 24 h after a session ends | Every file of the room, then the room's rows (R28) |
| 36 h after a room was created and never finished | Same |
| Any time | Files of removed snaps, and files whose room is gone |

Storage only allows deleting files through its API, so the database lists what to delete
(`photos_to_delete`) and the `cleanup-photos` Edge Function deletes it. `pg_cron` calls the
function every 15 minutes, and session end calls it straight away. Minors' photos are hidden
from the moment the session ends, even before the file goes.

**Hosted project setup (once):**

```bash
supabase functions deploy cleanup-photos
```

```bash
supabase secrets set CLEANUP_SECRET=<random secret>
```

Then in the SQL editor:

```sql
select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/cleanup-photos', 'cleanup_url');
select vault.create_secret('<same random secret>', 'cleanup_secret');
```

Until those are set the cleanup quietly does nothing.

## Staying in the room

The phone remembers its room. After a reload, crash or restart it signs back in with the same
guest login (kept by Supabase) and opens the screen the room is on, with snaps, lock-in, answer
and rules agreement restored from the server. While connected it re-reads on every realtime
event, after the realtime channel reconnects, when the app comes back to the foreground, and
every 10 s as a backstop. If the server can't be reached a "Reconnecting…" banner shows until it
can. **Back home** on the final screen forgets the room.

## Joining by QR

The lobby QR holds a join link: `JOIN_BASE` + code if you build with
`--dart-define=JOIN_BASE=https://your.domain/#/join/`, otherwise (on web) the address the app
is served from, so phones on the same network can scan straight in. The scanner on the join
screen accepts a link or a bare code and fills in the code. Without camera access it says so
and the code can be typed.

## Face hint

After each snap, ML Kit checks the photo for a face on the phone (Android and iOS only; web
skips it). No face doesn't block anything: the snap is marked unclear and gets a "?" at the
reveal for the room to check. A selfie with no face found suggests a retake. iOS needs 15.5+
for ML Kit; `ios/Podfile` and the Xcode project are set to that.

## Album

At the end of the session the final screen shows the podium, the titles (Champion from the
scores on the phone; the rest from `session_titles` on the server), a "Photos of you" strip to
review and remove from, and every kept photo grouped by round with its prompt and answer.
Removed photos and photos of 16/17-year-olds never appear.

**Save the album** renders a cover plus one 1080×1500 JPEG card per photo (prompt, answer,
who's in it, who took it, a Photo of the Night badge) and opens the share sheet. Desktop
browsers that can't share files get one zip instead.

## Test on your phone

Phone browsers only allow the camera on `https` pages, so the phone build is
served over https from the Mac, on the same Wi-Fi. `tool/phone_server.py`
serves the app and passes Supabase requests through on one address.

Swap `192.168.100.68` for your Mac's Wi-Fi address (`ipconfig getifaddr en0`).

1. Make a certificate once:

   ```bash
   mkdir -p .phone && openssl req -x509 -newkey rsa:2048 -nodes -days 365 -keyout .phone/key.pem -out .phone/cert.pem -subj "/CN=Caught Ya local test" -addext "subjectAltName=IP:192.168.100.68,DNS:localhost" -addext "extendedKeyUsage=serverAuth"
   ```

2. Build the phone version:

   ```bash
   flutter build web --release -o build/web_phone --dart-define=SUPABASE_URL=https://192.168.100.68:8443 --dart-define=SUPABASE_PUBLISHABLE_KEY=<key> --dart-define=TEST_MODE=true
   ```

3. Start the server: `python3 tool/phone_server.py`
4. On the phone, open `https://192.168.100.68:8443`. Safari warns the
   connection isn't private (the certificate is self-made): tap
   **Show Details**, then **visit this website**. Sign in with **Continue as test
   player**, or create an email account. Allow the camera.

If the Mac asks whether Python may accept incoming connections, allow it.
The certificate lives in `.phone/` and is gitignored.

## Live version (hosted)

| What | Where |
|---|---|
| Backend | Supabase project **Caught-Ya** (ref `pewutpjdcxqhxxdzneeu`) in the TarDaKa org |
| Web app | Netlify site `melodious-basbousa-419bfb` (public) |
| Photo cleanup | `cleanup-photos` Edge Function, `CLEANUP_SECRET` set, Vault entries set, pg_cron every 15 min |

Only the Caught-Ya project. The org's other project belongs to a different app: never push
these migrations there. Check before any remote change:

```bash
supabase projects list
```

**Database changes:** add a new file in `supabase/migrations/`, then:

```bash
supabase link --project-ref pewutpjdcxqhxxdzneeu
```

```bash
supabase db push --remote
```

**Edge Function changes** (`--use-api` builds it on Supabase, so Docker isn't needed):

```bash
supabase functions deploy cleanup-photos --use-api
```

**Web app update:** build with the hosted URL and the project's publishable key (Supabase →
Project Settings → API Keys; it's public, it ships in the page):

```bash
flutter build web --release -o build/web_live --dart-define=SUPABASE_URL=https://pewutpjdcxqhxxdzneeu.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable key>
```

Then zip the *contents* of `build/web_live` and drag the zip onto the site's **Deploys** page
in Netlify. Each production deploy uses 15 of the free plan's 300 monthly credits. Connecting
Netlify to this GitHub repo would make it automatic.

## Next

1. Play a full game on real phones with the live link: camera, snaps, QR join, reveal,
   album. Fix whatever testers report.
2. **Forgot password** (needs a custom SMTP sender in Supabase, since the built-in one only
   sends a few emails an hour).
3. Try the native Android and iPhone builds (camera, QR scanner, face hint); none have run
   yet. Dispute a tag at the reveal (R16).
4. Bodyguard protect picker (R36).
5. Rejoin from a *different* device: the app only looks for a room saved on this device.
   Look up the user's open room on the server instead.
6. `test/backend_test.dart`'s realtime test sometimes fails when the whole suite runs (passes
   on its own).
