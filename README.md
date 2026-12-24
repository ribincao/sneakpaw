# Sneakpaw

A small menu-bar cat for macOS 14 and later that behaves like one. It turns its head to watch your pointer, blinks, breathes and flicks its ears. It types when you type, purrs when stroked, swats at a teasing pointer and dozes off when you leave the Mac alone.

Every cat is a single painting. There are no sprite sheets and no video. The app takes the painting apart while it runs and moves it with a Metal mesh, a soft-body simulation and a small set of moods. [How it works](DESIGN.md).

| Follow the pointer | Stroke it | Tease it |
| :---: | :---: | :---: |
| ![A Siamese turns its head in depth to follow the pointer.](docs/media/follow.gif) | ![An orange tabby closes its eyes, purrs and kneads the keyboard while stroked.](docs/media/pet.gif) | ![A Li Hua tabby widens its pupils and swats at a fast pointer.](docs/media/hunt.gif) |
| **Type together** | **Leave it alone** | **Pick it up** |
| ![A Devon Rex types and light ripples across the keys.](docs/media/type.gif) | ![A Ragdoll sleeps, wakes and shakes its head.](docs/media/sleep.gif) | ![A Maine Coon swings from a hand with its legs trailing behind.](docs/media/lift.gif) |

## What it does

| You | The cat |
| --- | --- |
| Move the pointer | Eyes lead, the head follows, and a paw slides a tiny mouse |
| Click or scroll in any app | Its mouse button presses and its wheel turns |
| Type | Both paws tap in rhythm and its eyes drop to the keys. Turn on **Mimic Typing** to hit the matching keys |
| Stroke it without clicking | Fur bends under the pointer. Keep going and it purrs, closes its eyes and kneads |
| Dart the pointer around near its paws | Its pupils widen, it crouches, wiggles and swats |
| Leave the Mac for two minutes | It nods off. Any input wakes it, and it shakes its head |
| Double-click it | The desk jumps. Its ears flatten and its tail puffs up |
| Drag it | It hangs from your hand and swings, then lands with a thump |
| Send it a webhook event | It looks up and waves a paw at the bubble |
| Click it | Choose from thirteen cats |

The paw menu also has seven keyboards, three sizes, and **Purr and Key Sounds**. Sounds are synthesized and off by default.

## Installation

The living cat described above is version 0.2 and currently has to be built from source. The older 0.1 has the pointer, typing and pickup animations only.

[Download Sneakpaw 0.1 for macOS](https://github.com/ribincao/sneakpaw/releases/download/v0.1/Sneakpaw-0.1-macOS.zip) · macOS 14 or later · Apple silicon and Intel

Unzip the download, drag **Sneakpaw.app** into **Applications**, and open it. The 0.1 preview uses ad hoc signing and has not been notarized by Apple. If macOS blocks the first launch, see [Apple’s guide to opening apps safely](https://support.apple.com/102445).

### Build from source

With Xcode installed, clone the repository and build a locally signed copy on your Mac.

```sh
git clone https://github.com/ribincao/sneakpaw.git
cd sneakpaw
xcodebuild -scheme Sneakpaw -configuration Release -derivedDataPath build \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=- build
open build/Build/Products/Release/Sneakpaw.app
```

Choose **Cat** or **Keyboard** in the paw menu to switch independently. Ragdoll and Buttermilk are the defaults. Each choice is saved immediately.

Mouse tracking and typing rhythm work at launch. The rhythm comes from the count of key presses macOS keeps, which never says which key. Select **Mimic Typing** to show the actual keys, or turn it on and off again to stop typing animation altogether. Grant Input Monitoring in System Settings and restart if requested. Key labels exist only in memory for the animation. System-protected input can suspend monitoring. The app persists the window origin and the opt-in setting.

The command above uses ad hoc signing. macOS may ask for Input Monitoring again after a rebuild. For regular development, open `Sneakpaw.xcodeproj` in Xcode and select your own team under **Signing & Capabilities**. Keep the signing identity and bundle identifier consistent across updates.

## Developing

`tools/film.sh` plays scripted scenes through the app's own behaviour and renderer without opening a window.

```sh
tools/film.sh check                        # behaviour, stability, sound level and frame cost
tools/film.sh sheet out.png sleep 6        # all thirteen cats, six seconds into a scene
tools/film.sh strip out.png hunt lihua 10  # one cat across a scene
tools/gifs.sh                              # rebuild the animations above (needs ffmpeg)
```

After adding or repainting a cat, run `uv run tools/build-rig.py` to measure it again.

## Optional bubble webhook

While Sneakpaw is running, a local process can send a JSON event to `POST /v1/events` on `127.0.0.1`. Read the port and bearer token from the pairing file **for each delivery**. Both can change after a restart. The historical filename `codex-pair.json` is shared by all senders. Keep the token on your Mac.

### Version 1 schema

| Field | Type | Meaning |
| --- | --- | --- |
| `version` | integer | Required. Use `1`. |
| `source` | string | Required. Sender name used in the title, 1–64 characters, with visible text and no control characters. Built-in Codex uses `codex`. |
| `type` | string | Required. Use `turn.completed` for a reply or `connection.test` to verify delivery. Both display a bubble. |
| `event_id` | string | Required. 1–256 characters. Assign one ID per event and reuse it for retries. The receiver remembers the last 128 deliveries across sources and deduplicates by source and ID. |
| `preview` | string | Required. Up to 512 characters. The bubble previews two lines for six seconds. Hover to read the supplied preview and pause the timer; leaving restores the compact bubble and resumes the countdown. An empty string displays “Reply ready”. |
| `chat_name` | string or null | Optional. Use the chat title, or supply the project name when the title is unavailable. Omit it to display only the source. |

### Try a bubble

Run this on the same Mac with Sneakpaw open. The example uses Python 3 and the standard library.

```python
import json
import uuid
from pathlib import Path
from urllib.request import Request, urlopen

pair_file = Path.home() / (
    "Library/Containers/com.caolibin.sneakpaw/Data/Library/"
    "Application Support/Sneakpaw/codex-pair.json"
)
pair = json.loads(pair_file.read_text())
event = {
    "version": 1,
    "source": "My Agent",
    "type": "connection.test",
    "event_id": str(uuid.uuid4()),
    "chat_name": "Sneakpaw",
    "preview": "Your cat is listening.",
}
request = Request(
    f"http://127.0.0.1:{pair['port']}/v1/events",
    data=json.dumps(event).encode(),
    headers={"Authorization": "Bearer " + pair["token"], "Content-Type": "application/json"},
)
with urlopen(request, timeout=2) as response:
    print(response.status)
```

Expect HTTP 204 and a bubble titled **My Agent · Sneakpaw**. Retried duplicates also receive 204. HTTP 401 means the bearer token was rejected. HTTP 400 means the request framing or event was invalid. Send HTTP/1.1 with a Content-Length and a JSON body of at most 8 KiB.

### Ask your agent to connect

Copy this into a local agent that supports reply-completion hooks. Codex has a built-in setup helper below. Other agents need their own hook or script.

> Connect your local reply-completion hook to Sneakpaw using the version 1 webhook documented here. Use your name as the source, the chat title or project name as chat_name, and a short excerpt of your final visible reply as preview. Read the pairing file at delivery time without printing the token. Preserve my existing hooks and notification settings. When the cat is offline, finish the turn normally. First send a connection.test, then verify one real turn.completed reply. If your client lacks a completion hook, tell me before changing anything.

### Built-in Codex setup

Open Settings → Agent Notifications → Connect, copy the instructions, and send them to local Codex. The bundled installer requires Python 3. It adds an independent Stop command to the user's hooks.json and can be run again. Review the new command in the Codex CLI with /hooks. Start a fresh turn after trusting it. Preview Bubble tests the display; Connected records delivery of a turn.completed event.

The sandboxed app binds only to IPv4 loopback on an ephemeral port. Its pairing file in Application Support is private to the user. The hook posts at most 180 characters of the final reply and exits promptly if Sneakpaw is unavailable. The app retains the last delivery time, not message history. To disconnect, disable the Sneakpaw Stop command in /hooks.

## Who pays

Hobby: no buyer.

## License

[MIT License](LICENSE)
