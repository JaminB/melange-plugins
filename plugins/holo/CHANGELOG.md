## 1.3.0

- Party music from links: paste a YouTube, SoundCloud, Bandcamp or archive.org link (songs, sets, albums, playlists) or search internet radio and archive.org in the Music tab. Everyone hears it in step with the host, no Spotify needed. One mixed queue with repeat and shuffle, a volume slider, and a setting for game music (mute, duck or keep). Needs Melange 0.18; radio and SoundCloud may ask you to update the media pack (one click).
- Optional video behind the music: a small tile or a backdrop in the Music tab (setting "Video behind party music").
- Anyone can remove from the video and music queues; everyone sees who did, and the adder or the host can undo for 20 seconds. The host can narrow it ("Who can remove") or lock a member.
- Members can add before the host presses Start, and after a party ends.
- Works with older hosts and members: a Holo 1.2 host keeps its old rules.
- When the host leaves, the new host keeps "added by" for the old host's own videos and songs, and a video title that could not be fetched is tried again.

## 1.2.0

- Easier Spotify (Melange 0.14.1): sign in from the Music tab with one click. Spotify's page opens in your browser and the game comes back by itself with your account. No more Melange.ini.
- Spotify allows the shared app only a few accounts. If yours is not one of them, Holo walks you through making your own free Spotify app in the game: open Spotify's dashboard, copy the Redirect URI, paste your Client ID.
- Choose where the music plays: any Spotify device signed in to your account (this PC, your phone, a speaker, a console or the web player). Holo moves the music there and remembers it.
- An account card shows who is signed in and whether the account is Premium (once Spotify has told), with Sign out and Change app. Cancel no longer signs you out (Melange 0.14).
- Still works with Melange 0.13 (Client ID in Melange.ini) and 0.12 (no Spotify).

## 1.1.0

- Anyone in the watch party can add videos: paste a YouTube link, playlist or magnet link in the setup panel and the host's Holo checks it and adds it to the queue, marked with who added it. Members can remove what they added. The host can keep adding to themselves with the new "Who can add to the queue" setting. Needs the host on Holo 1.1.
- Spotify music (needs Melange 0.13 and a Spotify app Client ID in Melange.ini): link your Spotify account in the new Music tab, add songs from your saved songs and playlists to the party's music queue, and everyone who linked Spotify Premium hears the same song on their own Spotify, kept in step with the host. Others see what is playing. The music keeps going when you hide or minimise the player or close the panel; it stops on Stop music, at the end of the queue, or when you or the host leave the lobby.
- Adds are no longer lost when sent quickly: a link or song the host asks to wait for is sent again, and a failed add says why (and whose machine it concerns). Reopening the panel with F6 shows the Videos tab.
- Music pauses while a party video plays (host setting), and the game music stays silent while party music plays. A now-playing chip shows the song and opens the Music tab.

## 1.0.2

- While a magnet link's file list is being fetched, the setup panel says so and shows how many peers were found, and warns when none turn up after a minute. A magnet carries no file list; it comes from peers, which can take a minute or more.

## 1.0.1

- Adding a link now always says what happened: a torrent tells you when the video player could not start, and a YouTube link tells you when Melange has not downloaded yt-dlp yet.

## 1.0.0

First release. Needs Melange 0.12.0 or later.

- Watch parties: the lobby host plays YouTube videos, playlists or magnet links in a themed in-game player, synced for every player who has Holo.
- Corner player while you play, half-screen player during other players' turns (online), pill when minimised.
- Setup panel (F6): add links, queue with reorder and remove, torrent file picker, player list with pack and ping status.
- Game music is silenced during a party (setting).
- Media pack and yt-dlp download once, only after you click Download.
- Torrents share your IP address with the swarm.
