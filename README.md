# Sette

An iPhone podcast player with a ranked Feed, a time and mood filter, and cassette-inspired playback controls. Built in SwiftUI, SQLite, and AVFoundation. Requires iOS 17 or later.

## Run

Open `Sette.xcodeproj` in Xcode, choose the shared **Sette** scheme and an iPhone simulator, then run. Xcode resolves the pinned ZIPFoundation dependency. To run on your own device, choose a signing team and a bundle ID you control.

The checked-in project is ready to use. If you change targets or add source files outside Xcode, update `project.yml` and run `xcodegen generate` with XcodeGen 2.49 or later.

## Bring in a library

- Tap **Import history** and select a Pocket Casts database export ZIP or a private `.sette` file. You can also open a `.sette` file from Files.
- To add a show, search Apple Podcasts or paste its HTTPS RSS address. The library menu is in **Feed → Shows**.
- A Pocket Casts database export contains episode links, but can omit the RSS addresses needed to get new releases. Tap **Find feeds** to match them by name through Apple Podcasts, link one from its show page, or prepare an enriched library on a Mac.
- Imports merge episodes by ID. Reimporting preserves Sette playback progress and queue edits. The existing Up Next queue comes in folded on a fresh library. Sette does not sign in to or sync changes back to Pocket Casts.

## Listen

In Feed or Filter, tap the horizontal case or episode title to play it. Tap the show name to open the show. Swipe right for three keys: first in Next, last in Next, and the show’s page. All the way right puts it first without stopping. Swipe left to remove it. Touch and hold to mark an episode played, download it, and more. Active shows refresh when you open the app, at most once an hour, and occasionally in the background. Pull down on Feed to refresh them now, or refresh all linked subscriptions in the Shows menu.

The reels in each case show how far you’ve listened. Tape moves from left to right as the episode plays. The top of the recorder stands behind the tabs, with the tape that’s in it behind a small window. Press its key to play or pause. Tap it or pull it up, and the small window stands up and grows into the whole player. The tapes in Next wait behind it with their tops sticking out, the next one on the left.

In **Shows**, tap a spine to open the show. Its case comes out of the shelf, turns to its cover and lands on top of the page. The back button puts it away again. The icon beside search switches between the cassette shelf and the listening stats list. Sette remembers your choice and uses the list at accessibility text sizes.

The player is a shoebox tape recorder. The cassette stands on its end, so drag down on the reels to wind ahead or up to rewind. A quick flick on the reels skips 30 seconds ahead or 15 seconds back. A vertical swipe outside the reels puts the player away, back to what you had open. Swipe left for the next tape or right to turn it over for show notes. As soon as a tape starts to slide off its poles the show stops, and if you put it back it goes on. Tap the tape to play or pause, or tap the minute counter for the slider. Switching tapes preserves pause and follows the Feed order from when you opened the player. Eject stops the tape, puts the player away and lays the tape back in its case. It picks up where it stopped when you press play again.

In **Playback**, **Tape motion** changes how the next cassette arrives. Choose **Twin decks** for a pan in the direction of your swipe, **Tape drawer** for a sliding tray, **Flip changer** for a half turn, or **Original** for the hinged door. **Open case** controls both loading and ejecting. Eject returns the cassette to its spot in the list you left. If the episode isn’t visible there, the tape goes to the window in the bar, without scrolling or adding a recommendation. Reduce Motion skips these transitions.

On the back of the tape, tap the show’s name to open it or a time in the notes to jump there. Swipe either way across the notes to turn the tape back over.

Sette skips ads that a podcast’s host splices into the file. It finds the joins on the phone, in a temporary copy made while the episode plays. It can also skip sponsor segments identified by timestamps in the show notes. The reels race ahead for a moment, with a short zip that you can hear with the phone in your pocket. Tap the skipped time over the speaker to go back and hear the break. Turn **Skip ads** off in playback settings. It’s always off in Low Data Mode.

A slight pull slides the tape out of its case as you swipe. A tap of feedback marks each action threshold, the seat of the tape, and the catch closing. Turn off **Deck haptics** in Playback to silence the taps independently of the sounds.

On iOS 26 and later the lock screen shows the recorder with its reels turning. In Low Power Mode, with Reduce Motion, or while it’s paused the picture stands still. Everywhere else, like the Dynamic Island, you see the tape by itself.

When you start a tape or change episodes by hand, the motor whirs up as the door latches, with a little tape hiss. The voice comes up over it and both fade away. Resuming a pause and automatic advances stay immediate. Turn off **Deck sounds** to skip the lead-in.

Drag the reels or the time slider to hear **Slow Reel**, a sweep of the episode in the direction you’re winding. It fades when you stop moving. Only audio already on the phone is used, so sections that haven’t downloaded yet stay quiet. The skip keys keep their own clicks. Turn **Deck sounds** off in playback settings. The mechanical clicks and clunks are CC0. Their sources are in [Sources.csv](Sette/Sounds/Sources.csv).

Each show keeps its own tape and handwriting. Black, colored and clear shells are all in the mix. As the saved listening time for a show builds up, the shell picks up small scratches and the print wears at the corners. Wear starts at two hours and stops deepening at 100 hours. Detailed covers fill the label. To change how a cover sits on its tape, open the show and choose **Adjust tape art**.

Filter understands phrases like “30 minutes, light” and “an hour, serious.” Discover ranks a small, curated directory locally. Tap the play icon on a cover to listen while leaving the recommendation in place. The plus puts one episode last in Next without following the show. A swipe left skips it. **Open show** brings up all of a show’s episodes, also when you don’t follow it. It leaves nothing behind unless you play one, put one in Next, or follow the show. When a try-out ends, the tape comes up with its tab glowing. Snap the tab off to keep the show. If you don’t, the Feed asks once. **Remix** makes a new mix, and every pick says why it’s there.

Downloads finish with the phone locked. The first five episodes in Next save themselves over Wi-Fi and make room again once you’ve heard them, unless you turn off **Save what’s in Next** in Downloads. **On this phone** in Filter shows what plays without a connection.

When a show’s feed stops answering, its page says since when, with a button to try again.

Once a week Sette puts a copy of the library in Files, under **On My iPhone → Sette**, and keeps the last four. **Save a copy** in the Shows menu makes one right away. Open a copy on another phone, or use **Import history**, to bring everything back. A copy can include private feed addresses and your listening history, so share it with care.

## Optional private conversion

Use Python 3.10 or later. The converter requires no network connection or third-party Python packages.

```sh
python3 Tools/prepare_library.py "/path/to/export.zip" "$HOME/Library.sette"
```

To match RSS addresses locally, append `--index "/path/to/podcastindex_feeds.db"` using the unpacked [Podcast Index public catalog](https://github.com/Podcastindex-org/database). The optional `--deep "/path/to/shows.txt"` accepts one show name per line. Ambiguous feed matches remain unlinked.

The converter reads a copy of the SQLite database and its write-ahead log. It exports selected podcast, episode, and queue fields. The output is a ZIP container and **is not encrypted**. It can include private audio links and listening history. Keep it and the original export out of source control and app bundles.

## Privacy and network use

Listening history, favorites, and recommendations are stored or computed on the device. Sette has no analytics SDK, ad network, account server, or cloud-based recommendation service. Searches send the entered text to Apple, and Find feeds sends show names. RSS, playback, downloads, artwork, and Discover contact publishers and their hosting providers directly. Publishers can see the network requests they receive.

## Verification

Use **Product → Test** on an iPhone simulator. Tests use fabricated records and silent audio. Device archives exclude the simulator fixtures. The tests exercise date and listening cutoffs, sorting, refresh and reimport, queue edits, playback controls, background playback, and navigation.

## Dependencies and data

- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) reads backup archives. Its [MIT license](Sette/ZIPFoundation-LICENSE.txt) is included in the app.
- The mixtape is lettered in [Caveat Brush](https://fonts.google.com/specimen/Caveat+Brush) under the [SIL Open Font License](Sette/CaveatBrush-OFL.txt).
- Tapes also use [Patrick Hand](Sette/PatrickHand-OFL.txt), [Kalam](Sette/Kalam-OFL.txt) and [Gochi Hand](Sette/GochiHand-OFL.txt) under the SIL Open Font License, and [Permanent Marker](Sette/PermanentMarker-LICENSE.txt) under the Apache License 2.0.
- Public feed references in `Sette/Directory.json` were selected from the [Podcast Index catalog](https://github.com/Podcastindex-org/database). Episode text and artwork are loaded from publishers.
- Sette is an independent app. Pocket Casts is referenced for backup compatibility.
