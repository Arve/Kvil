# Decisions

Record settled product and technical decisions here. Each decision should have an ID, date, status, rationale and affected requirement IDs.

## D-001 — Local-first operation
- **Status:** Accepted
- **Decision:** Library, listening history and recommendations remain local. No cloud, external AI, telemetry or analytics.
- **Requirements:** PROD-004–PROD-008, SEC-001–SEC-003

## D-002 — Original audio files are immutable
- **Status:** Accepted
- **Decision:** Do not modify original audio files. Store corrections and scan results separately. `cover.jpg` may be written only when the user explicitly asks for it (changed by D-089).
- **Requirements:** PROD-006, LIB-004–LIB-005, META-009–META-010

## D-003 — R128 is authoritative for player normalization
- **Status:** Accepted
- **Decision:** EBU R128 is the player’s primary measurement system. ReplayGain is calculated and stored primarily for compatibility with third-party software.
- **Requirements:** NORM-020–NORM-024

## D-004 — Album normalization preserves track relationships
- **Status:** Accepted
- **Decision:** Album normalization uses one shared gain based on the loudest track's IL or highest MaxTP, depending on mode.
- **Requirements:** NORM-010–NORM-014

## D-005 — WiiM receives no application-applied normalization gain
- **Status:** Accepted
- **Decision:** Disable player-applied normalization gain for WiiM output. Retain measurements and gain metadata for possible future renderer support.
- **Requirements:** WIIM-020–WIIM-023

## D-006 — Normalization is off by default
- **Status:** Accepted
- **Decision:** Normalization is optional and disabled by default. When enabled, album normalization is the default context.
- **Requirements:** Normalization section 8

## D-007 — libebur128 is approved for loudness measurement
- **Status:** Accepted (2026-12-21)
- **Decision:** Vendor libebur128 source in `ThirdParty/libebur128/`, pinned to upstream commit 1f3fc73c9526c462405613e4fedca5d0f9fad9fc from https://github.com/jiixyj/libebur128. Approved exception to the external-dependency rule. Do not edit or update the vendored files without approval.
- **Rationale:** Established EBU R128 implementation (MIT licence), avoiding a custom implementation.
- **Requirements:** TECH-005, NORM-022
- **Build:** compile `ebur128.c` and `ebur128/once.pthread.c` only (not the other `once.*.c` files), with the vendored directory on the include path. `queue/sys/queue.h` carries its own BSD licence header.

## D-008 — Default loudness target is -16 LUFS, with Spotify and YouTube presets
- **Status:** Accepted (2026-12-21)
- **Requirements:** NORM-012

## D-009 — Gain is never positive; inter-sample over protection is a separate preference applying whenever normalization is on; queues use the loudness target
- **Status:** Accepted (2026-12-21)
- **Requirements:** NORM-016, NORM-017, NORM-031

## D-010 — Sidecar schema 1.0; complete scans carry all R128 and ReplayGain values
- **Status:** Accepted (2026-12-21)
- **Requirements:** NORM-020, NORM-023

## D-011 — Reconciliation: database if it matches the file, else sidecar, else ask
- **Status:** Accepted (2026-12-21)
- **Requirements:** Section 9.2

## D-012 — Record flipping is visual; optional press-next side change
- **Status:** Replaced by D-070 (2026-12-25)
- **Requirements:** Section 10

## D-013 — Minimum macOS is 27.2.1
- **Status:** Accepted (2026-12-21)
- **Requirements:** TECH-001

## D-014 — Database unencrypted by default, with a warning before enabling
- **Status:** Accepted (2026-12-21)
- **Requirements:** SEC-006

## D-015 — ReplayGain 2.0 is always calculated on import and library update
- **Status:** Accepted (2026-12-21)
- **Requirements:** NORM-020, NORM-026

## D-016 — File fingerprint is SHA-256 of encoded audio data
- **Status:** Accepted (2026-12-21); extended by D-037
- **Requirements:** Section 9.2

## D-017 — .r128x.log values are temporary until a full scan writes .r128x.json
- **Status:** Accepted (2026-12-22)
- **Requirements:** Section 9.4

## D-018 — Sidecar uses scan_has_errors instead of a status value
- **Status:** Accepted (2026-12-22)
- **Requirements:** Section 9.2

## D-019 — Compilations group across disc folders; Apple silicon only; measure at native sample rate
- **Status:** Accepted (2026-12-22)
- **Requirements:** META-011, TECH-001, NORM-025

## D-020 — Multi-disc grouping applies to all albums, with suggested merges when tags are incomplete
- **Status:** Accepted (2026-12-22)
- **Requirements:** META-011, META-012

## D-021 — Embedded tags win over folder and file names on conflict
- **Status:** Accepted (2026-12-22)
- **Requirements:** META-001, META-002, META-013

## D-022 — Album Artist is optional; "Various Artists" in it marks a compilation without a flag
- **Status:** Accepted (2026-12-22)
- **Requirements:** META-006, META-011, META-012

## D-023 — Grouping mistakes are accepted for now and corrected later from a folder view
- **Status:** Accepted (2026-12-22)
- **Requirements:** UI-011 to UI-014, META-002

## D-024 — File browser is in scope, supports multiple roots; Show in Finder is separate
- **Status:** Accepted (2026-12-22); supersedes the "later" timing in D-023
- **Requirements:** UI-011 to UI-018

## D-025 — Library, queue, output, keyboard, scale and server behaviour (section 18)
- **Status:** Accepted (2026-12-22); NORM-030 reading and SRV-001 default are proposed
- **Requirements:** Section 18, LIB-010, META-005, NORM-030, NORM-031

## D-026 — Output loss stops playback; strict queue; search with memory
- **Status:** Accepted (2026-12-22)
- **Requirements:** AUD-014, QUE-003, SRV-001, PERF-001, LIB-008, SRCH-001 to SRCH-003

## D-027 — Track skip without seeking; album-level Play; built-in regular expressions
- **Status:** Accepted (2026-12-22)
- **Requirements:** PLAY-001 to PLAY-003, SRCH-003, SRCH-004

## D-028 — Double-click starts an album at that track; partial album gain is flagged; agents wait for approval
- **Status:** Accepted (2026-12-22)
- **Requirements:** PLAY-004, NORM-018, AGENTS.md

## D-029 — The application is named Musica
- **Status:** Replaced by D-075 (2026-12-27)
- **Requirements:** TECH-010

## D-030 — App Sandbox is off
- **Status:** Accepted (2026-12-23)
- **Rationale:** The app needs user-chosen music folders, sidecar writes beside audio files and a local network server.
- **Requirements:** TECH-011, LIB-001, WIIM-001, section 9.2

## D-031 — Real hardware is tested by a human, never by automated tests
- **Status:** Accepted (2026-12-23)
- **Requirements:** TEST-001, TEST-002

## D-032 — WiiM integration uses community-provided APIs
- **Status:** Accepted (2026-12-23). The division of work with UPnP is settled in D-054.
- **Decision:** Use community-provided WiiM APIs. UPnP requirements WIIM-001 and WIIM-002 still stand. Libraries need separate approval.
- **Requirements:** WIIM-017

## D-033 — Build with Swift Package Manager; test with Swift Testing
- **Status:** Accepted (2026-12-23)
- **Decision:** No Xcode project. Shell scripts bundle and sign the app.
- **Rationale:** Both work with Command Line Tools alone; XCTest does not.
- **Requirements:** TECH-003, TECH-004, TECH-006 to TECH-008

## D-034 — Bundle identifier is local.musica.app
- **Status:** Replaced by D-076 (2026-12-27)
- **Rationale:** Changing it later can reset preferences and permissions.
- **Requirements:** TECH-007

## D-035 — The library database is SQLite from the macOS SDK
- **Status:** Accepted (2026-12-23)
- **Decision:** Use the system SQLite through a small wrapper, stored in `~/Library/Application Support/Kvil/`. Not SwiftData.
- **Rationale:** Direct control over batching and indexes at 100,000 tracks, built-in full-text search, no external dependency.
- **Requirements:** PERF-001 to PERF-003, TECH-005, SEC-006

## D-036 — Untagged tracks form inferred albums when their folder indicates one
- **Status:** Accepted (2026-12-23)
- **Requirements:** META-015, META-016, LIB-012, section 5.2.2

## D-037 — Quick fingerprint while scanning; full fingerprint, measurements and groove data in one later pass
- **Status:** Accepted (2026-12-23)
- **Rationale:** Reading up to 8 TB once instead of twice. Sampled hashes were verified to survive tag edits in FLAC, ALAC, AAC, MP3, WAV and AIFF.
- **Decision:** P2 computes quick fingerprints. P5 reads each file once for the full SHA-256, measurements and groove data. Until then tracks are "not measured", never successfully scanned.
- **Requirements:** LIB-006, section 9.2, VIN-011

## D-038 — Playback choices the specification left open
- **Status:** Accepted (2026-12-23)
- **Decision:** Singles play but do not queue. Previous on the first track restarts the album. Unreadable tracks are skipped; an unavailable folder stops playback. Copies play once. New outputs start at 100%.
- **Requirements:** AUD-015, AUD-016, PLAY-005, PLAY-006

## D-039 — Decode to one continuous stream in the output's format
- **Status:** Accepted (2026-12-23)
- **Decision:** `AVAudioFile` decodes and trims encoder padding, one sample-rate converter spans tracks of the same format, and `AVAudioEngine` plays the result. Files without gapless information (some MP3, raw AAC) keep their short gap; nothing is guessed.
- **Rationale:** Tested on synthetic tones: joins are exact for WAV, FLAC and ALAC, and the length is right for MP3 and AAC.
- **Requirements:** AUD-002 to AUD-004, AUD-009

## D-040 — Windows do not use tabs
- **Status:** Accepted (2026-12-23)
- **Requirements:** UI-020

## D-041 — Browsing choices the specification left open
- **Status:** Accepted (2026-12-23)
- **Decision:** Cover order, user-chosen covers, the recently played rule and "No genre" as in UI-021 to UI-024. Online cover lookup (META-008) is planned separately, because it needs consent and a choice of service.
- **Requirements:** UI-021 to UI-024

## D-042 — One browsing window
- **Status:** Accepted (2026-12-23)
- **Decision:** The New Window command is removed. There is one player and one place in the library, so a second window would only mirror the first.
- **Requirements:** UI-025

## D-043 — Search runs in memory
- **Status:** Accepted (2026-12-23)
- **Decision:** An index of folded names is built from the database when first needed, and dropped when the library changes. Not SQLite full-text search.
- **Rationale:** No extra writes (PERF-003), any part of a word can match, and regular expressions use the same data. 100,000 synthetic tracks take about 0.25 seconds in a debug build.
- **Requirements:** SRCH-001 to SRCH-003, PERF-002

## D-044 — Seeking is allowed, with an option to disable it
- **Status:** Accepted (2026-12-23); supersedes the "without seeking" part of D-027
- **Requirements:** PLAY-001, PLAY-007

## D-045 — Direction for Now Playing and the playback controls
- **Status:** Accepted (2026-12-23). Details in D-046.
- **Decision:** Cover on the left with large controls on the right, a background that takes on the cover's character, and Liquid Glass controls at the bottom. Keeping the display awake becomes a preference.
- **Requirements:** AUD-012, UI-026 to UI-028, KEY-002, KEY-005, KEY-006

## D-046 — Details of the Now Playing, album and Home design
- **Status:** Accepted (2026-12-23)
- **Decision:** Cmd-Left and Cmd-Right skip tracks, because seeking from the keyboard is not important. Volume changes need Cmd, so they are always deliberate. No repeat. The album page, bottom bar and Home follow Apple Music's content area; the sidebar follows this specification. With seeking off, the position is shown but cannot be changed. Home includes recently added albums, and Kvil reopens where it was left.
- **Requirements:** KEY-002, KEY-005, PLAY-001, PLAY-007, UI-026 to UI-033

## D-047 — Original year and release year are separate
- **Status:** Accepted (2026-12-23)
- **Decision:** Both years come from tags (`ORIGINALDATE`, `ORIGINALYEAR` and their ID3 and iTunes forms) or from the user. No online lookup; a lookup such as Discogs needs consent and its own decision (META-007). Known files are read once more to find the original year.
- **Rationale:** 24 of 267 folders sampled in the user's library already have it, from MusicBrainz tags.
- **Requirements:** META-017

## D-048 — A cleared field is unknown
- **Status:** Accepted (2026-12-23), after a trial
- **Decision:** Each field has two labelled commands. Clear hides the tag. Use Tag removes the correction, so the field follows the tag again, also if the file is retagged later.
- **Requirements:** META-018

## D-049 — File browser choices
- **Status:** Accepted (2026-12-23)
- **Decision:** The browser shows folders with music known to the library, read from the database, so it works offline. The filters for lossy music and singles do not apply to its tracks. A nested root is shown only as its own top-level entry. Grouping decisions include subfolders after asking.
- **Requirements:** UI-011, UI-016 to UI-018, UI-034 to UI-036

## D-050 — Choices for measuring that the specification left open
- **Status:** Accepted (2026-12-23)
- **Decision:** Files that match neither the database nor the sidecar are measured again without asking. Silent tracks are scan failures. Albums without values play at their normal level.
- **Requirements:** Section 9.2, NORM-034 to NORM-036

## D-051 — Groove data is stored in the database
- **Status:** Accepted (2026-12-23)
- **Decision:** 20 points a second for each side, collected in the full pass.
- **Rationale:** Computing it when a record is shown took 11 to 14 seconds per album from the user's network share. Storage is about 35 MB for 237 hours of music. It can always be recalculated.
- **Requirements:** VIN-011, PERF-003

## D-052 — Album loudness from stored blocks
- **Status:** Accepted (2026-12-23)
- **Decision:** Each track keeps a histogram of its 400 ms loudness blocks in steps of 0.1 LU. Album ReplayGain is calculated from these, so a new grouping needs no new pass over the files.
- **Requirements:** NORM-026

## D-053 — How sidecars are written and read
- **Status:** Accepted (2026-12-23)
- **Decision:** One file per folder, named after it like the logs. Names include the user's corrections. A new library uses the values at once and checks the fingerprints in the full pass. Files that are not understood are never replaced.
- **Rationale:** A sidecar does not save the full pass, because comparing the fingerprint means reading the whole file, and groove data is only in the database.
- **Requirements:** NORM-037 to NORM-039, sections 9.2 and 9.3

## D-054 — How Kvil controls a WiiM
- **Status:** Accepted (2026-12-25)
- **Playing is superseded by D-058.**
- **Decision:** Standard UPnP plays the music, with the next track sent ahead for gapless playback. The community-documented WiiM HTTP API gives status and volume. No library is added. If ALAC is not gapless this way, WiiM's own playlist service is the next candidate, after asking the user.
- **Requirements:** WIIM-002, WIIM-007 to WIIM-012, WIIM-017, AUD-003

## D-055 — WiiM behaviour that the specification left open
- **Status:** Accepted (2026-12-25)
- **Decision:** Unsupported formats are skipped, never converted. The maximum volume starts at 100%. Kvil gives way when another source takes over. A lost WiiM is a lost output. The Mac stays awake while playing to a WiiM.
- **Requirements:** WIIM-024 to WIIM-028

## D-056 — A WiiM is offered every format
- **Status:** Accepted (2026-12-25), to be confirmed on hardware
- **Decision:** Kvil offers the device each original file and skips it only if the device refuses it or has not started it after 12 seconds. The device's own format list is not used.
- **Rationale:** The list of a WiiM Amp Ultra (firmware 5.2.833833) has neither ALAC nor AIFF. Going by it would skip nearly the whole library, which is ALAC.
- **Requirements:** WIIM-009, WIIM-010, WIIM-024, TBD-008

## D-057 — Kvil polls the WiiM and uses its own small HTTP layer
- **Status:** Accepted (2026-12-25)
- **How often, and the use of events, is superseded by D-059.**
- **Decision:** Status and position are read once a second while playing and every three seconds otherwise. UPnP events are not used. HTTP is built on Apple's Network framework, for serving files and for requests. The device's certificate is not verified, because it signs its own. Nothing secret is sent.
- **Rationale:** WIIM-012 asks for polling anyway. The Network framework needs no exception to the app's transport security. No dependency is added (TECH-005).
- **Requirements:** WIIM-002, WIIM-007, WIIM-012

## D-058 — A WiiM gets whole playlists
- **Status:** Accepted (2026-12-25)
- **Decision:** Kvil gives the WiiM the playing album and the queued albums as one playlist, with WiiM's own PlayQueue service. Next, Previous and choosing a track move within it. Albums queued later are added to its end. If the device does not accept that, they start when the playlist has ended.
- **Rationale:** With one track at a time, the real device was unreliable at changing tracks, skipped playable ones, and its app showed a new session each time. The user's own mockup plays the same way as decided here, without these faults.
- **Risk:** The service is not officially documented. Its format follows the mockup and community sources.
- **Requirements:** WIIM-002, WIIM-007, WIIM-017, AUD-003

## D-059 — The WiiM reports changes, and polling is the safety net
- **Status:** Accepted (2026-12-25)
- **Decision:** Kvil subscribes to the WiiM's UPnP events and asks for its state as soon as one arrives, at most about three times a second. It also asks once a second, because not every change may be reported. While nothing plays from Kvil, that is one small question instead of two. A physical input takes over at once, without a second confirmation.
- **Rationale:** The user found Kvil slow to follow, but does not want the WiiM disturbed by constant questions.
- **Requirements:** WIIM-007, WIIM-012, WIIM-026

## D-060 — When a WiiM counts as lost
- **Status:** Accepted (2026-12-25)
- **Decision:** After 4 seconds without an answer while Kvil plays there, each question waiting at most 2 seconds. A notice says that the connection was lost. While nothing plays, Kvil waits 30 seconds, not counting sleep, so that waking the Mac does not change the output.
- **Requirements:** WIIM-027, AUD-014

## D-061 — A lost network is not a lost WiiM, and not a broken track
- **Status:** Accepted (2026-12-25)
- **Decision:** When a WiiM no longer answers, Kvil asks macOS whether this Mac still has the address it used. If not, the notice is "This Mac lost its network connection.", otherwise "<name> stopped responding.", both with "Playback stopped." A file on a share that cannot be read while there is no network, or because its server does not answer, stops playback with one notice. This holds for local outputs too. Only a fault of the file itself skips a track.
- **Rationale:** Requested by the user, who saw tracks reported as skipped after turning off Wi-Fi. Asking macOS sends nothing and needs no permission.
- **Requirements:** WIIM-027, AUD-014, AUD-015

## D-062 — Nothing above 384 kHz for now
- **Status:** Accepted (2026-12-25)
- **Decision:** Files above 384 kHz are listed under the files that could not be read, with the reason, and are not indexed or played on any output. Files indexed before are read again by the next scan. Other files are not.
- **Rationale:** The user's WiiM does not play them, and the user is fine with refusing them. Whether to support them stays open (TBD-014).
- **Requirements:** AUD-017

## D-063 — Artists have an identity of their own
- **Status:** Accepted (2026-12-25), built
- **Decision:** Each artist is a row with an ID, and has a list of spellings. Each album refers to its artist by ID. That reference is what counts; spellings only choose the artist of an album that has none yet. The database records whether a spelling or an album was assigned by Kvil or by the user, and Kvil never changes the user's choice. The name shown is the spelling that most of the artist's albums use. An artist whose albums all get a new name keeps its ID. If that name already belongs to another artist, the two become one, and a favorite is kept. Favorites can be albums or artists, by ID. "Unknown artist" and "Various Artists" are not artists.
- **Rationale:** The same artist can be written in several ways, such as "AC/DC", "AC / DC" and with other slash characters, and two artists can share a name. Requested by the user. Joining artists by hand can then be added without changing the database (TBD-015).
- **Requirements:** META-019 to META-022, UI-019

## D-064 — After a lost network, continue only if nothing has changed
- **Status:** Accepted (2026-12-25), not built yet
- **Decision:** When the network returns, Kvil compares the renderer with what it left. If it still plays Kvil's playlist, Kvil follows it again. If it has another input, is not playing, or has another queue, Kvil stops. A lost local output is different: playback stops at once (AUD-014).
- **Requirements:** WIIM-029, AUD-014

## D-065 — Only the user joins artists
- **Status:** Accepted (2026-12-25), changes D-063
- **Decision:** Every spelling is an artist of its own. Only names that look identical count as the same: spaces around the name and the way Unicode builds up a letter are ignored. A later "Merge with" command, offered where there are close candidates, joins artists (TBD-015). Schema 7 separates spellings that schema 6 joined. The artist keeps its ID and favorite under the name it was shown with. Correcting the tags so that two artists get the same name still makes them one, because the user wrote the name. Collecting tracks into one album ignores case and repeated spaces, as before D-063, because that does not join artists.
- **Rationale:** Decided by the user. Tags cannot tell a misspelling from another artist, or list collaborators reliably (TBD-017).
- **Requirements:** META-020, META-021

## D-066 — Look for devices only on known networks
- **Status:** Accepted (2026-12-25), built
- **Decision:** On an unknown network Kvil does not search until the user chooses "Look for Devices". Choosing a WiiM there makes the network known. All networks the Mac is on must be known, apart from VPN tunnels. A network is recognised by the hardware address of its router, which macOS tells without asking for permission. Kvil stores only a hash of it, on this Mac. A new router means a new network.
- **Rationale:** Requested by the user, so that a Mac on public Wi-Fi does not search it or show itself. Network names are easy to copy, and reading them needs access to the location. A router's address can be copied too, but only by somebody who has been on the home network, and searching reveals no music.
- **Requirements:** WIIM-030

## D-067 — The media server is closed unless opened
- **Status:** Accepted (2026-12-25), built, except browsing the library
- **Decision:** Sharing is turned on for each network by itself, separately from D-066. Who gets an answer is in D-068.
- **Rationale:** Requested by the user: the library must not be visible on public Wi-Fi unless asked for. UPnP has no passwords, so an address on an approved network can still be faked. Limiting it to chosen networks keeps that to people on the user's own network.
- **Requirements:** SRV-001 to SRV-004

## D-068 — The media server answers known WiiM devices only
- **Status:** Replaced by D-069 (2026-12-25), apart from what it says about WiiM devices, announcements and the name of the server
- **Decision:** With sharing on, every WiiM that Kvil has found with Bonjour can use the server. There is no list of devices and nothing to approve. Kvil compares the network address of a request with the addresses of those devices, and asks for these again when something searches, at most every five seconds. Requests from others are cut off without an answer. Kvil answers searches (SSDP) and sends no announcements, because those reach every device. The server is called "Kvil" and does not tell the name of the Mac or its owner.
- **Rationale:** Decided by the user after trying a list of devices to approve: Kvil already knows the WiiM, and unknown devices in Settings only confuse. The log showed that the WiiM itself fetches the library for the WiiM Home app, so the phone should need no access. The user's iPhone also searches as a DLNA client of its own, and gets no answer.
- **Consequences:** Other brands of players cannot use the server. SRV-001 speaks of "compatible streamers"; for now these are WiiM devices.
- **Requirements:** WIIM-001, SRV-002, SRV-003

## D-069 — A new device is asked about when it first browses
- **Status:** Accepted (2026-12-25), built
- **Decision:** With sharing on, every device on the network can find Kvil and read its description. Browsing is open to the WiiM devices that Kvil knows. When another device browses for the first time, Kvil shows "[device name] is trying to connect" with Allow and Don't Allow, and remembers the answer. The device waits up to 30 seconds, and the question stays after that. At most five questions wait at once. Settings has one button that makes Kvil ask again, and no list of devices. A device is recognised by a hash of its hardware address, and its name comes from the router. Refused devices still see Kvil, but get "Access denied".
- **Rationale:** Decided by the user. D-068 assumed that the WiiM fetches the library for the WiiM Home app. That was wrong: with only the WiiM let in, Kvil disappeared from the app, and the log showed the phone's searches being ignored. Phones do not say what they are in their searches (the app calls itself "mac/1.0 UPnP/1.1 upnpx/1.0"), so the question cannot be limited to Apple devices. Asking about browsing, and not about searching, keeps devices quiet that only look around.
- **Consequences:** Devices on a network with sharing on can see that Kvil is running. A hardware address can be copied by somebody on the same network. A phone that changes its private address is asked about again.
- **Change (2026-12-30), asked for by the user:** Prompted by D-091. Kvil hangs up on devices that are not on the shared networks themselves, such as those on a VPN, and on programs that use this Mac's loopback. Requests must be meant for the address they came to, so that a web page cannot make a browser fetch the library for it. A request that names no address is accepted, because some players leave it out and browsers do not.
- **Change (2026-12-30), decided by the user:** A WiiM is asked about like every other device. Before, any device that called itself a WiiM got in without a question. A question now goes away after 2 minutes, because an old one could be answered without knowing what caused it, and the same device cannot bring up a new one for 10 minutes. The dialog says that the name can be false, and pressing Return does not allow the device, because the question can appear while the user types. A device with a copied hardware address is still taken for the one that was allowed.
- **Change (2026-12-30), approved by the user:** Fetching a track or album art brings up the question too, not only browsing. The WiiM fetches the music that was found with a phone, and would otherwise be refused without the user being asked.
- **Requirements:** WIIM-001, SRV-002, SRV-003

## D-070 — How the vinyl record looks and behaves
- **Status:** Accepted (2026-12-25)
- **Decision:** Clicking or dragging on the record places the spotlight: the angle gives the direction, and the distance from the centre how low the light is. The record is turned by hand only if the user has chosen to pause between sides, with a button that shows only during that pause. The label is the album cover, cut to a circle. Only albums without one get two colours with title and artist, as in the mockup (corrected by the user, who had not meant a label in the colours of the cover). A setting chooses between record and cover. No tonearm.
- **Rationale:** Decided by the user. A click can mean only one thing, and turning the record matters only when the music waits for it.
- **Consequences:** The shader is compiled from source when the first record is shown, so building needs no Metal compiler. A disc may hold up to 52 minutes, because the specification says "approximately 50".
- **Requirements:** VIN-010, VIN-012 to VIN-014, UI-010

## D-071 — Groove spacing follows a real record
- **Status:** Accepted (2026-12-25)
- **Decision:** The space for each turn grows with the level, from about 0.03 mm in silence to 0.19 mm at full level (at 33⅓ RPM), and is squeezed only if the side would not fit.
- **Rationale:** Measured on a photo of side A of "MCMXC a.D." (`Mockups/enigma-mcm.jpeg`) against the same tracks in the user's library. The spacing there went from 0.070 mm in the quietest track to 0.119 mm in the loudest. The earlier rule gave the same order, but half the difference.
- **Requirements:** VIN-008, VIN-011

## D-072 — The record as the eye sees it
- **Status:** Accepted (2026-12-25)
- **Decision:** Gaps between tracks are 0.9 mm with one line, and are left out where the level never drops below about −48 dB within a quarter of a second of the join. In the user's library that is 418 of 3,189 joins, such as "Time" and "The Great Gig in the Sky". The music is spread out by up to 45 % so that most sides end 10 mm from the label. The lead-in is as on `Mockups/enigma-mcm.jpeg`, 5 mm and nearly plain. Light from everywhere is much weaker, with a few glints.
- **Rationale:** The user's observations. The wide runout on that record is a special case, and a camera catches more light than the eye does.
- **Consequences:** The proportions between loud and quiet tracks still follow D-071, but not the absolute spacing.
- **Requirements:** VIN-005 to VIN-007, VIN-015

## D-073 — Whatever moves all the time is not drawn by SwiftUI
- **Status:** Accepted (2026-12-25)
- **Decision:** The playback position is drawn by an AppKit view (`PositionControl`) that moves its own layers, without any layout. The same goes for anything else that changes several times a second. It draws nothing while the window is hidden.
- **Rationale:** The user saw over 40 % processor use while playing on a WiiM. Every step of the position, four times a second, made SwiftUI lay out the whole window again. Measured off screen on an M1, with a simulated WiiM: 15 to 22 % before, also while paused, and 0.1 to 1.7 % after. The connection to the WiiM takes 1 to 3 %. On the real WiiM, measured once with the user's permission: 10 to 28 % before, 1 to 3 % after, on every page. A SwiftUI view of its own for the position was tried first and did not help, because AppKit still went through the layout of the whole window.
- **Consequences:** Dragging, the keyboard and VoiceOver are handled by the AppKit view. A test checks that moving causes no layout. Baseline for PERF-004, on an M1 while playing: up to 2 % of a core on Home, Albums, an album page and the full window with a cover, 8 to 9 % with the turning record, and under 1 % when paused. The size of the window makes no difference, from 900 × 600 to maximized on a 2560 × 1440 screen. In full screen there: 2 to 3 % on an album page and 10 to 11 % with the turning record. Drawing the record takes the graphics chip 0.6 ms (756 pixels wide) to 2.4 ms (1800, the largest) of the 16.7 ms for each picture. Opening Albums for the first time takes 10 to 30 % for about 10 seconds at the maximized size, while covers are loaded, and after that about a second.
- **Requirements:** PLAY-001, PLAY-007, UI-027, UI-028

## D-074 — Waiting at the end of a side
- **Status:** Accepted (2026-12-25), reviewed by the user
- **Decision:** With "Pause until I turn the record over" on, the output gets only the music up to the end of the side, and the rest when the user turns the record. The setting works whether or not the record is shown, and also between discs, but not between albums. Play, the space bar, media keys and Next turn the record too, because the button is only in the Full Window Player. Turning the setting on while music plays restarts the output at the same place.
- **Rationale:** The surface simply changing, the setting and the button without a label were decided by the user. An output that runs out of music stops exactly between two tracks. Pausing it there would be too late on a WiiM, which moves on by itself.
- **Consequences:** On a WiiM it takes a few seconds before Kvil knows that the side has ended. Someone who goes back to the side before with the WiiM's own controls hears both sides without a pause.
- **Requirements:** VIN-010

## D-075 — Kvil, public under GPL version 3
- **Status:** Accepted (2026-12-27)
- **Decision:** The application will be named Kvil, nynorsk for rest. The source is public at https://github.com/Arve/Kvil under the GNU General Public License, version 3. The licence gives no right to the name or the icon. Code from others is not accepted for now.
- **Rationale:** Other music players are already named Musica. Forks are welcome but must stay free software. The user must be able to publish in the Mac App Store, whose terms are widely seen as conflicting with the GPL, so every copyright holder would have to agree.
- **Consequences:** TECH-010 and D-029 change. Older records in this file and in `TASKS.md` use the new name, although the application was called Musica until 2026-12-27. The trademark registers have not been searched.

## D-076 — Bundle identifier is io.github.arve.kvil
- **Status:** Accepted (2026-12-27)
- **Decision:** The identifier follows the repository's address, so that it is unique and can be used in the Mac App Store. Settings, logs and queues use it too. The library is in `~/Library/Application Support/Kvil/`.
- **Rationale:** Changing it later resets settings and permissions, so it is done together with the new name.
- **Consequences:** macOS asks again for access to the local network. Musica had one user, whose library and settings were copied by hand, so the application has no code for moving them.
- **Requirements:** TECH-007, TECH-010

## D-077 — Translations are plain files, with English as the key
- **Status:** Accepted (2026-12-27). The languages were chosen by the user.
- **Decision:** Texts are written in English in the code, and looked up in `Resources/<language>.lproj`: `Localizable.strings` for texts, `Localizable.stringsdict` for words that depend on a number, and `InfoPlist.strings` for what macOS asks on Kvil's behalf. The first translations are Norwegian Bokmål and Nynorsk. Without a match, English is shown. The choice in Settings is stored in `AppleLanguages`, as the setting for each application in System Settings does, and applies the next time Kvil opens.
- **Rationale:** String catalogs need a compiler that comes only with Xcode (TECH-003). macOS chooses the language of its own menus and dialogs when an application opens, so changing only Kvil's texts at once would mix two languages.
- **Consequences:** `Scripts/test.sh` fails if a text has no translation, or a translation is no longer used. The compiler lists the texts, so none has to be remembered. Messages from the library stay in English in the database, and are translated when shown (`StoredText`). Titles, artists and genres are never translated.
- **Requirements:** UI-040, UI-041

## D-078 — Album art from the Cover Art Archive
- **Status:** Accepted (2026-12-27). The plan was approved by the user.
- **Decision:** Missing album art is looked up at MusicBrainz, which knows the albums, and fetched from the Cover Art Archive, which has the images. Only the user starts a search, after consenting once. An unclear match is left alone. In Norwegian the interface says "omslagsbilde" and "omslagsbilete", chosen by the user.
- **Rationale:** Both services are open and need no account. Apple's service was ruled out by the user. A wrong image is worse than none.
- **Consequences:** SEC-001 has one exception. Both services, and the Internet Archive, which hosts the images, see the user's IP address. The question about consent says so. MusicBrainz allows one request a second, so many albums take time.
- **Requirements:** META-007, META-008, META-010, META-023 to META-025, SEC-001, SEC-003, UI-021, UI-043

## D-079 — Similar albums are found by how they sound
- **Status:** Accepted (2026-12-27). What the user meets was decided by the user. The method won its second test, and the user chose to analyse the whole library.
- **Decision:** An album's page shows similar albums, and Home shows recommendations that follow the time of day. Both compare how the music sounds, from several measurements together. "Not similar" affects only the pair. No reasons are shown.
- **Rationale:** Someone who browses often opens an album to find something related, and hears at once whether a match is right. Tempo or genre alone misleads: rap at 83 BPM can be far more intense than a classical piece. In the user's library, 23 % of the albums have a genre, and none of those checked had tags for tempo, mood or lyrics.
- **Consequences:** Culture and lyrics are not considered. Files measured before must be read in full once more. That was decided after a test, in which the new measurements clearly beat loudness alone. Genre could not be compared, because few albums have one.
- **Requirements:** REC-001 to REC-009, UI-005 to UI-007

## D-080 — The user tags languages
- **Status:** Accepted (2026-12-27)
- **Decision:** Albums are tagged with languages from the context menu, also many at once through an artist or folders. The tags do not affect recommendations yet.
- **Rationale:** The language field in the user's files said English for 250 of 251 albums, also Norwegian ones. Guessing from titles is unreliable and would need another framework that exists only on Apple's systems (TBD-023).
- **Consequences:** Language belongs to albums and tracks, never to artists, who may sing in several (META-027, pointed out by the user). The menus for artists and folders are only shortcuts, and say so.
- **Requirements:** META-026, META-027, META-002

## D-081 — Star ratings help Home
- **Status:** Accepted (2026-12-27)
- **Decision:** Albums can be rated from one to five stars. Clicking the current rating removes it, as decided by the user. Favorites change from a star to a heart. Home uses ratings, favorites and listening, and offers "Suggest less often". Similar albums use none of these.
- **Rationale:** The listening history is short, so it cannot tell which albums the user loves but has not played for years. Favorites and listening say only what the user likes, never what they do not.
- **Consequences:** UI-019 changes. It said that there are no ratings.
- **Requirements:** UI-044, UI-045, REC-010 to REC-013, UI-019

## D-082 — The queue survives a restart
- **Status:** Accepted (2026-12-27). Asked for by the user.
- **Decision:** The playing album, its current track and the queued albums are restored when Kvil opens, after a quit, a crash or a restart of the Mac. Nothing starts by itself, and Play starts at the beginning of the track, or where the user has moved the position slider (PLAY-008). An album whose files are gone leaves the queue, with a notice. An album in an offline folder stays.
- **Rationale:** The user wants to press Play and go on. After a restart of the Mac, a network share is often not connected yet, so offline cannot count as gone.
- **Consequences:** QUE-003 and UI-033 change. They said that the queue does not survive a restart. A restart no longer empties the queue, and the user still cannot remove albums from it. The queue is saved at every change, not when Kvil quits.
- **Requirements:** QUE-003, UI-033, UI-018

## D-083 — Artists can be exempt from recommendations
- **Status:** Accepted (2026-12-27). Asked for by the user.
- **Decision:** "Never Recommend This Artist" removes all albums of an artist from similar albums and from the recommendations in Home. It is a setting, not a rating.
- **Rationale:** The user's collection spans over three decades. It holds artists that the user no longer wants to hear, but keeps.
- **Consequences:** The artist's albums still take part in the comparison of sounds, so that other rows stay the same apart from the albums that disappear.
- **Requirements:** REC-014, REC-001, REC-006

## D-084 — An album has to fit its artist, and genre counts a little
- **Status:** Accepted (2026-12-28), after the third test with the user.
- **Decision:** 15 % of the comparison is how the artist sounds as a whole. The same kind of genre brings albums 10 % closer, and another kind puts them 10 % further apart.
- **Rationale:** A row takes the best album of each artist. With many albums, one that is not typical was enough for an artist to appear almost everywhere. The user did not want to hold artists back for being prominent in the collection, and that also did worse in the test.
- **Consequences:** The numbers are the same for everyone. Nothing in Kvil is learned from the user's collection, so that the method is not made for one person. "Tune my recommendations" is to let users adapt it to their own collection.
- **Requirements:** REC-002, REC-001

## D-085 — Search is a place of its own
- **Status:** Accepted (2026-12-28). Asked for by the user. Not built yet.
- **Decision:** Search is a section in the sidebar, with a top, results and what is opened from them. The field in the toolbar shows suggestions, and is a shortcut to it. Choosing another section clears the search.
- **Rationale:** Results used to cover any section for as long as there was text in the field, so the sidebar seemed not to work.
- **Consequences:** Typing no longer replaces the page. The history brings back a search that was cleared.
- **Requirements:** SRCH-005 to SRCH-010, SRCH-015, UI-047

## D-086 — Operators and saved searches
- **Status:** Accepted (2026-12-28). Built.
- **Decision:** Everything in a search must match, a minus excludes, and there is no plus. Ranges are written `73-113`. Regular expressions are written between slashes. A search can be saved with a name. Loudness has no minus, and `attenuation` tells how much an album is turned down. A dynamics score comes from the stored loudness and peaks.
- **Rationale:** In a library of one's own, a loose match is noise. Regular expressions as a preference for the whole field could not be combined with operators. Without the minus, a higher loudness number means quieter, so the question "what must be turned down" got an operator of its own.
- **Consequences:** SRCH-003 changes, and the preference for regular expressions is gone. No file has to be measured again.
- **Requirements:** SRCH-003, SRCH-011 to SRCH-014, SRCH-016, SRCH-017

## D-087 — Saved searches in searches, and apart from the suggestions in Home
- **Status:** Accepted (2026-12-28). Decided by the user.
- **Decision:** `saved:` includes a saved search in another. `sort:suggested` gives a varied but steady order. The suggestions that Kvil makes by itself in Home stay apart from saved searches for now, even if they come to work like searches with operators that are not shown. Merging them can be tested later.
- **Rationale:** The operator is not called `mood`, because many saved searches are not moods. Home follows the hour and the user's habits by degrees, while a search is yes or no.
- **Consequences:** Exempt artists (REC-014) are left out of the suggestions, and still found by searches.
- **Requirements:** SRCH-014, SRCH-020, SRCH-021

## D-088 — Home learns from the user, without defaults for the time of day
- **Status:** Accepted (2026-12-28). Decided by the user. Changes D-079.
- **Decision:** Home assumes nothing about what suits an hour. It starts with a varied mix, and learns from the user's own listening. A simple method comes first. A small neural network on the user's Mac gradually gets a part in the order, as far as it predicts the listening better. Stopping an album at the first or second song, and never opening it again, is a signal against it.
- **Rationale:** What suits a morning depends on culture, habits and working hours. A test with one listener would have made that person's taste the default. A network alone would need more listening than a new user has.
- **Consequences:** Home does not follow the time of day in the first weeks. Early stops are recorded from now on. Learning across users is not possible, because listening is never uploaded (PROD-005, SEC-001).
- **Requirements:** REC-006, REC-010, REC-015, REC-016

## D-089 — Album art is saved in music folders on request
- **Status:** Accepted (2026-12-29). Asked for by the user, who approved the plan.
- **Decision:** One command saves all album art that Kvil keeps as `cover.jpg`, for the whole library or chosen folders. There is no command for one album. What could not be saved, and what has no album art, is listed in Music Folders.
- **Rationale:** Other players find the image too. Doing it one by one is too tedious, and the list shows which albums need an image by hand.
- **Consequences:** Kvil writes images beside the music, but never replaces or deletes one, and never changes audio files. The list is a small file beside the database, so the database stays the same.
- **Requirements:** META-009, META-010, META-025, UI-022

## D-090 — All tags are stored, and IDs are used before names
- **Status:** Accepted (2026-12-29). Asked for by the user, who approved the plan.
- **Decision:** Every text tag is stored in the database. A search for album art uses the release ID in the tags, then the disc ID that some programs write in their log when they copy a CD, and then the artist and title.
- **Rationale:** With a release ID, the Cover Art Archive can be asked directly, without MusicBrainz, which is often too busy. IDs leave nothing to guess. AccurateRip IDs cannot be looked up at MusicBrainz.
- **Consequences:** SEC-001 allows disc IDs, and everyone is asked for consent once more. Schema 18 reads all files again once. Several albums are never joined in one search, because MusicBrainz does not document it.
- **Addition (2026-12-29), suggested by the user:** A search for several albums goes through them in rounds (META-030), so that a busy MusicBrainz does not stop Kvil from trying the albums that do not need it. The logs of all the albums are read before the first round.
- **Change (2026-12-29), asked for by the user, who approved the plan:** The search is a queue that waits when a service is busy, and tries again. Before, a refusal ended it for good. [MetaBrainz explains](https://blog.metabrainz.org/2026/12/29/overloaded-apis-503-responses-and-the-global-rate-limit/) that these refusals come from the sum of all users, but does not say how long to wait.
- **Change (2026-12-29), decided by the user:** The wait is 25 to 40 seconds. It was 15 to 60 minutes at first, and then 60 to 90 seconds. A fixed number of requests from all users gets through each second, so a longer wait gives no better chance, and with nine of ten refused, a search of 155 albums would have taken months. MusicBrainz allows one request a second, so this is at most a 25th of that.
- **Addition (2026-12-29), approved by the user:** A disc that is in several albums at MusicBrainz is used when the artist and title fit exactly one of them. Before, it was not used at all, which left out nine well-known albums of the user. Notes in brackets in a title still count, because "(Original Demos)" is other music. They are rare enough for the user to choose an image.
- **Requirements:** META-024, META-025, META-028, META-029, META-030, SEC-001, SEC-003

## D-091 — The server is never public
- **Status:** Proposed (2026-12-30), wanted by the user. For a possible split into client and server (TBD-025).
- **Decision:** Kvil never sets up access from the internet, and never opens ports on a router. It listens only on networks the user has approved, and refuses source addresses from outside them. UPnP is never available over a VPN. Kvil's own clients must always be paired, and their connection encrypted, also on the local network. Access over a VPN such as Tailscale is off by default and turned on separately.
- **Rationale:** UPnP has no login. Public access would need accounts, sessions and constant security maintenance.
- **Consequences:** Neither a local address, nor a request from the same machine, nor a hardware address proves who is asking. Routers, containers and proxies can hide the real source. Changing anything, or reading the listening history, needs a paired client. UPnP stays read-only (SRV-004). Kvil cannot prevent a user from exposing it by other means, and the documentation must say so.
- **Requirements:** SRV-002, SRV-003, SRV-004

## D-092 — Sharing stops with the last window
- **Status:** Accepted (2026-12-30), built
- **Decision:** The library server runs only while Kvil has an open window, unless the user has turned on "Keep sharing when all windows are closed", which is off by default. Settings counts as a window, and so does a minimized one. The choice to share on a network is kept meanwhile. If a new device asks while there is no window, the icon in the Dock bounces, and the question is shown when a window opens.
- **Rationale:** Approved by the user. A closed window looks like a closed app, and a question about a new device was not seen before it went away.
- **Consequences:** Music that was started from the WiiM Home app stops when the last window closes, because the WiiM fetches it from this server. Music that Kvil itself plays to a WiiM comes from another server and goes on.
- **Change (2026-12-30), approved by the user:** A question that the user cannot see is also told in a notification from macOS, because the icon does not bounce while Kvil is in front, also when it has no window. A click opens Kvil with the question. The notification has no button to allow the device, because the name can be false and the dialog says so. It goes away with the question. macOS asks for permission when the user turns on "Keep sharing when all windows are closed", or when a window opens if the setting is on and macOS has not asked yet. Without it, sharing works all the same, and Settings tells that a question can be missed.
- **Requirements:** SRV-001, SRV-003

## D-093 — The record is drawn at −16 LUFS
- **Status:** Accepted (2026-12-31). Decided by the user, who approved the plan, and the merge after a trial build.
- **Decision:** The groove data of an album is multiplied by one value when the record is drawn, so that the whole album is at −16 LUFS. The value is limited so that the true peak of the album does not go above 0 dBTP. Quiet albums are turned up, as far as that limit allows. There are still 20 points a second.
- **Rationale:** Real records are not cut as loud as many files are, because a groove that is cut too loud can be unplayable. The user compared the drawings with a real record. −16 looked better than the level of the file, and the difference from −18 was not meaningful.
- **Consequences:** Loud albums get shallower and narrower grooves. The loudness and true peak are already in the database, so nothing is stored or measured again, and another target needs only a new constant. Whether there is a gap between tracks (VIN-015) is still decided from the stored data.
- **Requirements:** VIN-011, VIN-017

## D-094 — Album art, vinyl and synthwave are equal choices
- **Status:** Accepted (2026-12-31). Asked for by the user, who approved the plan, and the result after two trial builds.
- **Decision:** The full window player has three pictures. A button goes through them, a small menu beside it and Settings choose one, and Kvil remembers it. The landscape that was only an easter egg is one of them, called Synthwave. The hidden keys still show it, without changing what is remembered. It is drawn at the level of the record (D-093), except that loud albums are turned down only half as many decibels.
- **Rationale:** The user wants to see how the level changes the landscape, and to have it as a proper picture. The hidden keys may be used for something else later.
- **Consequences:** The first visualizer (VIS-001) comes earlier than planned. Choosing one for an album or an artist (VIS-002) is still for later. Loud albums get lower walls, but not as low as at −16 LUFS.
- **Change (2026-12-31), asked for by the user after the first trial:** At the full −16 LUFS, loud albums lost some of their drama. In a sample of 150 albums from a real library, the tall walls of the loudest fell from 0.80 to 0.35 of the full height. With half the decibels they are at 0.52, and other loud albums at about 0.6, like ordinary ones.
- **Requirements:** VIN-013, VIN-016, VIN-017, UI-010, VIS-001

## D-095 — Northern lights, and the picture alone on the whole display
- **Status:** Accepted (2026-12-31). The user's idea, who tuned it and approved the result.
- **Decision:** Aurora is the fourth picture. It is calm where Synthwave is fast. The green light follows the music within about a second, the red light within half a minute, as real northern lights do roughly, and the sky starts to brighten before a loud part, because Kvil knows what is coming. The hidden keys no longer show Synthwave. They show the chosen picture alone in full screen, and Esc leads back.
- **Rationale:** The user got the idea from a track made of magnetic measurements. Synthwave is a proper choice now (D-094), so the hidden keys were free for something else.
- **Change (2026-12-31), decided by the user after the first trial:** No mountains below. One lies on one's back to see northern lights, so the view is straight up. The rays then spread out from one point, as they do under real ones. The stars twinkle, because still ones looked dead.
- **Change (2026-12-31), decided by the user after the second trial:** Not straight up, but just over the horizon, so that neither mountains, fields nor snow show. About as many stars as in the first trial, small, with only a little twinkle. They follow the clock, at the speed of the real sky, so that they have moved after a few hours. Music data for them would be overkill.
- **Change (2026-12-31), decided by the user after tuning:** The stars are real, from the HYG database, as seen from a fixed place, Kautokeino, so Kvil never needs to know where the user is. The user tuned 30 values with sliders while ten varied tracks played. The most stars and the strongest twinkling were chosen, with a darker sky, softer rays and some light in silence. One value differs from the user's: strong sounds run along the curtains with 0.9 instead of 1.1, because the test for flashes failed otherwise.
- **Projection:** stereographic, from the horizon in the north. The user saw that the Big Dipper was stretched as it came in from above. An ordinary lens does that at the edges of a wide view. The new one keeps shapes, and only makes things about a third larger at the top than at the horizon.
- **Data:** 4,242 stars in 25 KB, made by `Scripts/pack-stars.py`. The HYG database is under CC BY-SA 4.0, and so is `StarData.swift`. That licence allows use in a work under version 3 of the GPL. The Yale Bright Star Catalogue was not used, because it is not clear that changed versions may be shared.
- **Consequences:** The pictures that follow the music are drawn with at most 4 million pixels, and macOS scales them up on larger displays. All code is written for Kvil.
- **Requirements:** VIN-013, VIN-016, VIN-017, VIS-001, VIS-003, VIS-004, VIS-005, KEY-008

## D-096 — Box sets are recognised from more than disc markers
- **Status:** Accepted (2026-12-31). Reported by the user, who approved the plan.
- **Decision:** Folders beside each other with the same title and album artist are also joined when they are numbered with `#` and the file names or track numbers confirm it, or when the track numbers go on from folder to folder. Copies in one folder, a choice about one folder, and a compilation flag on only some discs no longer split a set.
- **Rationale:** A box set without disc tags was shown as one album for each disc. Some artists number the tracks through all discs. Ripping programs can flag one disc of a set as a compilation.
- **Limits:** `#` alone is only a suggestion, and never counts in album titles, because it is also used for volumes. Editions beside each other (D-020, META-014) have overlapping numbers, and stay apart without a question.
- **Consequences:** Two folders with different names are joined if their numbers go on. The user can undo it with Separate Albums. The version of the rules is kept in a number that SQLite sets aside for applications (`application_id`), so earlier versions of Kvil can still open the database.
- **Requirements:** META-011, META-012, META-013, META-014, UI-012

## D-097 — Needlecam is abandoned
- **Status:** Rejected (2027-01-01) by the user, after trying it.
- **Decision:** Kvil gets no ride inside the groove of the record. The idea was to draw the groove from the samples of the music, in time with it. Do not take it up again unless the user asks.
- **Rationale:** It is too chaotic, and potentially harmful to people with photosensitive epilepsy until the sound is downsampled by at least 2048 (about 21 points a second at 44.1 kHz). That limit is the user's judgement from looking at it. It was not measured, and does not mean that 2048 is safe.
- **Background:** At true speed, about 170 groove widths pass between two pictures at 60 a second, so the pictures have nothing in common. Another lens or place for the camera does not change that. Only a slower ride or fewer points do.
- **Consequences:** Kvil was never changed. The test app is in `Tools/Needlecam` on the branch `needlecam`, which is not meant to be merged.
- **Requirements:** None changed. VIN-002 and VIN-013 would have stood in the way.

## D-098 — The user can choose between likely tempos
- **Status:** Approved by the user (2027-01-01).
- **Decision:** The analysis stores the other tempos that fit a track, not only the best one. In Edit Info the user chooses between them, or types one, for one track at a time. The choice is used in searches, in the comparison of albums and by the synthwave landscape. The landscape still goes to half or double when that fits the hits clearly better.
- **Rationale:** Some music has several tempos that are all right. For a well-known song in 6/8, listeners gave three different numbers: the beat, and the quick notes counted one by one or two by two. No formula can choose for everyone. What matters most to the user is that the pictures follow the energy of the music.
- **Consequences:** The database gets a new version, and every track is analysed once more. That is done together with the change to the formula that the user's tapping led to, so that it happens only once.
- **Also decided (2027-01-01):** a tempo below 88 becomes the double, or the triple if that fits better, when the music has at least 4 hits a second, but never more than 200. The user would rather have a tempo that is too fast than one that is too slow, because it can be corrected in Edit Info. Published tempos are often the fast ones too. Some slow songs therefore get a faster tempo than they feel like.
- **Not now:** several tracks at once, because tempos differ within an album.
- **Requirements:** META-032, META-002, SRCH-011, REC-002, VIN-016.
