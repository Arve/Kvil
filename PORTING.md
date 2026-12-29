# Porting to Linux and Windows

**Status:** a direction under consideration, written down on 2026-12-29. Nothing is decided or planned (TBD-023), and macOS remains the only platform. Do not start on any of this unless the user asks.

**Any agent that works on porting MUST follow "Copyright" below.** MUST, MUST NOT, SHOULD and MAY mean the same as in `SPECIFICATION.md`.

## What the user wants
- Kvil may at some point run on at least Linux and Windows.
- It need not look identical there. Each platform's own best practices come first.
- Kvil's source is not copied and rewritten for each platform. What it needs from Apple's frameworks is provided by a platform-aware set of libraries.
- These libraries MAY be a separate project, limited to what Kvil uses.

## The idea
- **One shared core:** library, search, recommendations, queue and WiiM control stay in Swift, which also runs on Linux and Windows.
- **A separate compatibility project** provides the rest on those platforms. The Mac version keeps using Apple's frameworks, and never depends on it.
- **An interface for each platform,** written for that platform on top of the shared core.

| Part | Size (2026-12-29) | What happens to it |
|---|---|---|
| Shared logic in `KvilLibrary`, `KvilNetwork` and `KvilPlayback` | About 10,000 lines | Shared, with small adaptations |
| Files in the same modules that use Apple's frameworks | About 4,000 lines | Get another implementation on each platform |
| `KvilUI` | About 7,500 lines | New for each platform. Logic that does not draw anything can be shared |
| `KvilVinyl` | About 700 lines | The layout can be shared. The drawing cannot |

## What to imitate, and what not to
| Framework | What Kvil uses | Approach |
|---|---|---|
| Accelerate | About 20 functions | The same calls |
| CryptoKit | SHA-256 | The same calls. Swift Crypto offers them |
| Folder watching and network changes | A few calls each | A small interface of our own |
| Images | Reading, scaling and saving | A small interface of our own |
| Network | Connections, a listener and device discovery | A small interface of our own |
| Audio | Reading, converting and playing | An interface of our own. The hardest part of the core |
| Metal | One renderer and its shader | A new renderer |
| SwiftUI and AppKit | Most of the interface | Not imitated. A new interface for each platform |

Apple's calls are imitated only where they are few and simple. Everywhere else an interface of our own is less work, fits other platforms better, and is safer.

## Copyright
These rules apply to people and agents alike. They are working rules, not legal advice.

### Sources that MUST NOT be used
Do not open, search, print, copy, translate or summarise any of these:
- Apple's SDKs: header files, Swift interface files (`.swiftinterface`), module maps, symbol lists (`.tbd`), and documentation comments inside them.
- Source code from Apple, **including what Apple has released as open source**.
- Apple's sample code, also when it is shown on a documentation page, in a video or by others.
- Leaked, decompiled or disassembled code. Do not decompile, disassemble or list the symbols of Apple's binaries.
- Other projects that reimplement Apple's frameworks, whatever their licence, unless the user has approved that project by name.
- Code from forums, blogs and question sites.

An agent MUST NOT reproduce code it remembers from any of these. "I know how this is usually written" is not a source.

### Sources that MAY be used
- Apple's public documentation on developer.apple.com, for what a function does. Describe it in your own words. Do not copy its text.
- Kvil's own source and tests, for which calls are needed and what is expected of them.
- What Kvil or a test program does when it runs on a Mac: what goes in and what comes out.
- Published standards, such as RFCs and EBU R128, and textbooks and papers for methods. Implement the method, and do not copy the code printed in them.
- The public documentation of a library that the user has approved.

### Libraries
- A new library needs the user's approval, as always (`AGENTS.md`). State its licence, and whether it can be combined with version 3 of the GPL.
- Swift itself, its standard library and Foundation, and libraries such as Swift Crypto and SwiftNIO, contain code from Apple. They MAY be used unmodified as dependencies, once approved, through their public documentation. Their source MUST NOT be read to learn how to write something of our own.
- Keep every library's licence and copyright notices with it.

### Apple's symbols, fonts and sounds
Kvil's interface uses SF Symbols and Apple's system font. Do not ship these, or copies of them, on other platforms. Use the icons and fonts of the platform, or ones with a suitable licence. The same applies to sounds and pictures from macOS.

### How this is ensured
1. **Work where Apple's code is not present.** The compatibility project is written and built on Linux or Windows, or in a virtual machine or container without Apple's SDK. An agent on a Mac MUST NOT work on it if it can read the SDK.
2. **Imitate as little as possible.** Copy only names and parameters that Kvil calls. Choose the structure, the helpers and the comments yourself.
3. **Record the origin.** The project keeps a file `PROVENANCE.md`. Every imitated function has a line there, with the page of the documentation it was written from, the date, and the test that shows it works. Code without such a line is not merged.
4. **Constants.** If the documentation does not give a value, do not look it up in a header. Use an interface of our own that does not need it.
5. **Check before merging.** The person or agent who reviews a change goes through the list of forbidden sources, and compares the change with `PROVENANCE.md`.
6. **When in doubt, stop and ask the user.** Not knowing whether a source is allowed means that it is not.

### If something forbidden has been seen
1. Stop, and tell the user what was seen, where, and what has been written since.
2. Do not commit that work. If it is committed, tell the user before anything is uploaded.
3. The part is written again in a new session that has not seen the source, from allowed sources only.

No rule can guarantee that an agent never repeats something it was trained on. This is why little is imitated, why the origin is recorded, and why someone else reviews it.

## Rules for the compatibility project
Its first commit SHOULD contain an `AGENTS.md` with the section "Copyright" from this file, and an empty `PROVENANCE.md`. The user chooses its name and licence.

## What will be hard
- **Playback:** playing without gaps has to be proven again with another decoder, above all for AAC and MP3.
- **Measurements:** loudness and the analysis of sound have to give the same values everywhere. Otherwise volume and recommendations differ.
- **Paths:** Kvil expects `/` between folders, which Windows does not use.
- **Swift and the interface:** how well Swift works with the toolkits for Linux and Windows is not known.
- **Upkeep:** every feature is designed and tested once for each platform. New use of Apple's frameworks in Kvil has to be followed by the other project.

## Suggested order
1. **Trial:** `KvilLibrary` and its tests on Linux. It needs the maths, SHA-256, images, folder watching and reading of audio, but no interface or sound output.
2. Decide with the user, from the trial, whether to go on.
3. Networking and playback on Linux.
4. An interface for Linux, then Windows.

## What this means for Kvil today
- New logic SHOULD stay out of the files that draw the interface, because what is there has to be written again.
- Nothing else changes. Do not add libraries or interfaces for other platforms before they are needed.

## Still open
- Whether to port at all, and which platform comes first (TBD-023).
- Whether Linux and Windows each get an interface of their own, or share one.
- Which toolkits and libraries to use. Candidates that have not been checked: GTK with libadwaita, WinUI, FFmpeg, miniaudio, Swift Crypto and SwiftNIO.
- The name and licence of the compatibility project.
