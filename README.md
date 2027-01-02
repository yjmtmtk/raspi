# raspi-kiosk

English | [日本語](README.ja.md)

Turn a Raspberry Pi into a kiosk: switch it on, and it opens the web page you chose in full screen. Connect it to a TV or a monitor.

Prepare a microSD card on a Mac, put it in the Raspberry Pi, and you are done.

**[Try it in your browser](https://yjmtmtk.github.io/raspi-kiosk/?ui=en)**: answer the questions and see what the TV shows. Nothing is written to a microSD card.

```bash
curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/make-sd.sh | bash
```

- Reopens the page by itself if the browser crashes or freezes
- Works in landscape and portrait
- Lets you use the page with your TV remote (on TVs that support HDMI-CEC)
- Opens a settings page when you press Back five times on the remote, so you can change the Wi-Fi, URL, rotation and more in front of the TV
- Does not switch off at a light touch of the power button. You confirm on the screen, or hold the button
- Puts everything you do after the setup in one command, `kiosk`

> [!NOTE]
> **What has been tested**: preparing the microSD on a Mac (including writing the OS), setup, Wi-Fi, USB camera, power button and landscape display, all on a real Raspberry Pi 5. TV remotes (HDMI-CEC), HDMI audio, portrait display and the Pi 4 have not been tested on real hardware yet. Automatic recovery was tested in a virtual environment.

> [!NOTE]
> **Languages**: the screens on the TV, `make-sd.sh`, `setup.sh` and the `kiosk` commands are available in English, Japanese, Korean, and Simplified and Traditional Chinese.

**Contents**: [Set up](#set-up) | [Settings on the TV](#settings-on-the-tv) | [Connect to Wi-Fi](#connect-to-wi-fi) | [Change the URL](#change-the-url) | [Show your own pages from the microSD](#show-your-own-pages-from-the-microsd) | [Use the Raspberry Pi from a page (API)](#use-the-raspberry-pi-from-a-page-api) | [Rotate the screen](#rotate-the-screen) | [Update](#update) | [Copy to more devices](#copy-to-more-devices) | [Undo](#undo) | [Troubleshooting](#troubleshooting) | [How it works](#how-it-works)

## Set up

**You need**: a Raspberry Pi 4 or 5, a microSD card, a screen with HDMI, and a network (Ethernet or Wi-Fi).

There are two ways.

- **[A. Just insert the microSD](#a-just-insert-the-microsd-mac)**: prepare the card on a Mac. You never have to log in to the Raspberry Pi
- **[B. Run it on the Raspberry Pi](#b-run-it-on-the-raspberry-pi)**: for when you have no Mac, or the Raspberry Pi is already running

### A. Just insert the microSD (Mac)

1. Insert the microSD in the Mac. It can be empty or used for something else before. You are asked before anything is erased
2. Run this in Terminal

   ```bash
   curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/make-sd.sh | bash
   ```

   After you answer [the questions](#questions-in-make-sdsh), it downloads the latest **Raspberry Pi OS Lite (64-bit)**, writes it to the microSD, and checks what was written (press `s` to skip the check). It asks for the password of your Mac once. Your answers are saved on the Mac, so from the second card you only confirm them

   When Raspberry Pi OS moves to a new generation (it is Trixie now), or there is a newer version than the one you downloaded before, it tells you and asks which OS to write. If you just press Enter, it writes the latest version of Trixie, which was tested

   The Mac needs at least 4 GB of free space. The downloaded OS (about 560 MB) stays in `~/Library/Caches/raspi-kiosk` for the next card, until a newer version of the same generation is downloaded. You can delete it

   It only offers to erase a removable microSD or USB stick, and only when exactly one is inserted. It never picks a disk inside the Mac or an external hard disk or SSD

3. Put the microSD in the Raspberry Pi, connect the screen, and switch it on. The Raspberry Pi downloads the latest `setup.sh`, runs it, and becomes a kiosk in about 10 minutes the first time. The screen shows the progress. After that, it starts in 20 to 30 seconds (measured on a Pi 5, depends on the network)

If the screen says "Cannot connect to the internet", the Wi-Fi password may be wrong. Start again from step 2.

You can also use a microSD that you wrote with [Raspberry Pi Imager](https://www.raspberrypi.com/software/) (**Raspberry Pi OS Lite (64-bit)**). Then the OS is not written again, and it starts with the questions. In Imager, you can press **SKIP CUSTOMISATION** on the "Customisation" screens (hostname, user, Wi-Fi and so on). Use this way if make-sd.sh cannot write the OS.

Besides the OS, the microSD holds only your answers and an instruction to download and run `setup.sh` on the first boot. Even a card you made some time ago installs the version that is the latest when you switch it on.

To log in, use `ssh pi@name.local`. Every device gets its own name, like `kiosk-1a2b3c`. You can see it on the screen during the setup and on the [settings page](#settings-on-the-tv). You log in with the SSH key of your Mac, so there is no password. If the setup fails, look at `kiosk-log.txt` on the microSD.

To change the name, log in, run `sudo raspi-config nonint do_hostname new-name`, and restart.

The Wi-Fi password is kept as plain text on the microSD until the setup is finished, and in `~/.config/raspi-kiosk/settings` on the Mac after that too.

#### Questions in make-sd.sh

If you just press Enter, the value in `[ ]` is used. It is what your Mac is set to, your last answer, or the standard value, in this order.

| Question | Answer |
| --- | --- |
| Language | Language of the next questions, the screens on the TV and the `kiosk` commands: `1` Japanese, `2` English, `3` Korean, `4` Simplified Chinese, `5` Traditional Chinese |
| Erase everything? | Asked when the microSD has no Raspberry Pi OS. USB sticks are offered too, so check the name and size of the disk before you type `y`. If you just press Enter, nothing is erased |
| microSD already used | `1` erase everything and start over with the OS, `2` keep the OS and write only the settings, `3` stop. If you just press Enter, it stops and changes nothing |
| OS to write | Asked when a new generation or version is out and there is more than one to choose from. Pick a number. With "already downloaded", there is no download to wait for, and the card gets the same version as before |
| URL | URL to open. `-` opens [your own pages on the microSD](#show-your-own-pages-from-the-microsd) |
| Size of PUBLIC_HTML | [Size in GB of the drive for your own pages and videos](#make-room-for-large-files). With `0`, no drive is made, and you can put up to about 400 MB of pages in `public_html` in `bootfs`. You cannot change it later. Not asked for cards smaller than 14 GB |
| Rotation | `0` landscape, `90` portrait, `270` portrait upside down |
| Wi-Fi name | The network your Mac is on is filled in. `-` for Ethernet |
| Wi-Fi password | It is shown as you type, so that you can spot mistakes |
| Country | Two-letter code of the country where you use the Wi-Fi. With the wrong country, it may not connect |
| SSH | Do you want to log in later? With `n`, SSH is off and no key is stored. To turn it on later, you have to make the microSD again |

From the second card, it shows your last answers after the language. If they are fine, just press Enter. The size of PUBLIC_HTML is asked again only if your last size does not fit on the card.

### B. Run it on the Raspberry Pi

#### 1. Write the OS to the microSD

In [Raspberry Pi Imager](https://www.raspberrypi.com/software/), choose **Raspberry Pi OS Lite (64-bit)**.

If you set the user name, password and Wi-Fi and turn on SSH before writing, you do not need a keyboard on the Raspberry Pi.

#### 2. Switch it on and log in

Insert the microSD, connect the screen, and switch it on. To log in from another computer:

```bash
ssh username@hostname.local
```

You can also use a keyboard on the Raspberry Pi. If the Wi-Fi is not set up yet, [connect to it](#connect-before-the-setup) first.

#### 3. Install

```bash
curl -fLO https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/setup.sh
bash setup.sh       # portrait: bash setup.sh 90 (270 if it is upside down)
```

It asks for the language and the URL to open. If you just press Enter, the value in `[ ]` is used. At the end the Raspberry Pi restarts by itself and opens the page in full screen.

If something fails or SSH disconnects, the settings it changed are put back automatically. Run the same command again.

> [!IMPORTANT]
> The page you open can use the camera and microphone without asking. Only set a URL that you trust.

## Settings on the TV

Press **Back on the remote five times within 2 seconds** to open the settings page. On a keyboard, press Esc five times, or Ctrl+Alt+S. It opens over any page, even without a network.

You only need the arrow keys and OK. You type with an on-screen keyboard, or with a real one if it is connected.

| Item | What you can do |
| --- | --- |
| Wi-Fi | Choose a network and connect. If it fails, the previous Wi-Fi comes back |
| Page to show | Enter a URL, choose a page you opened before, or switch to [the pages on the microSD](#show-your-own-pages-from-the-microsd) |
| Volume | Change it with left and right |
| Sound output | Automatic, or one of the connected devices: the TV (HDMI), a USB or Bluetooth speaker and so on |
| Display | Rotation, resolution, and when to turn the screen off at night. If the picture disappears, it goes back after 15 seconds |
| System | Update, restart, turn off, clear browser data, factory reset |
| Language | English, Japanese, Korean, Simplified Chinese, Traditional Chinese |

It also shows the name of the device, the network, the IP address, the free space on the microSD, and whether there is a new version.

**Connection** tells you how well the connection is working, such as a weak Wi-Fi signal or an unstable link to the router. The numbers below it are the round trips to the router and to the internet. It measures only while the settings page is open and updates every few seconds. It works even if [the API is not allowed](#from-a-site-on-the-internet).

- Your page stays open behind the settings. Press Back to return to where you were. The settings also close after 5 minutes without a key press
- **Sound output**: starts as Automatic, which prefers a USB device over the TV. If the sound disappears when you connect a USB microphone that has a headphone jack, choose the TV here. The choice is kept after a restart. Automatic is used only while the chosen device is disconnected
- **Screen off at night**: stops the video signal. Press a key to turn the screen on for 10 minutes. It does not turn off until the clock has been set from the internet
- **Language**: changes the settings page, the how-to page, the power menu and the `kiosk` commands. Sites are also told that you prefer this language, from the next time they are opened. The first language is chosen in `make-sd.sh` or `setup.sh`
- **Clear browser data**: if an old version of a page does not go away, choose **Clear cache only**. You stay logged in. Clearing everything also removes cookies, logins, and data that pages saved on the device (IndexedDB, OPFS and so on). **Clear one site** lists how much each site has saved and clears only the one you choose. None of these changes the files in `public_html`, the URL, Wi-Fi or other settings
- **Factory reset**: removes the URL (and the earlier ones), saved Wi-Fi networks, logins, resolution, night setting, volume and sound output, and restarts. The name, language, rotation and the contents of `public_html` stay
- If `sudo` needs a password on your device, only the update does not work here. Use `kiosk update` over SSH

> [!IMPORTANT]
> Other devices and the page being shown cannot open the settings page. But anyone who can use the remote or a keyboard can.

## Commands

After the setup, log in over SSH and use `kiosk`. `kiosk` alone lists the commands.

| Command | What it does |
| --- | --- |
| `kiosk status` | Show the current state |
| `kiosk url` | [Change the URL](#change-the-url) |
| `kiosk wifi` | [Connect to Wi-Fi](#connect-to-wi-fi) |
| `kiosk rotate 90` | [Rotate the screen](#rotate-the-screen) |
| `kiosk screen` | [Show or change the resolution](#screen-size) |
| `kiosk update` | [Update to the latest version](#update) |
| `kiosk undo` | [Undo the setup](#undo) |

## Connect to Wi-Fi

```bash
kiosk wifi
```

Choose a network by number and enter the password. From then on it connects automatically. If it cannot connect, the previous Wi-Fi comes back.

- **Over SSH**: changing the network can disconnect SSH. The rest runs in the background, so wait a minute or two and log in again. Run `kiosk wifi` again to see the result
- **Save a network for another place**: choose `0`, enter the name and password, and choose to save only. It connects automatically when you switch it on in range
- **If you cannot log in over SSH**: connect a keyboard and use the same command in [maintenance mode](#maintenance-mode). The messages are in English there, because the text screen cannot show the other languages

### Connect before the setup

`kiosk` is not installed yet, so use the command in Raspberry Pi OS.

```bash
sudo nmtui
```

Choose the Wi-Fi in "Activate a connection" and enter the password. Move with the arrow keys, press Enter to choose and Esc to go back.

**If the list is empty**, the Wi-Fi country may not be set. Run this and try again. Replace `US` with the two-letter code of your country.

```bash
sudo raspi-config nonint do_wifi_country US
sudo nmcli radio wifi on
```

## Change the URL

```bash
kiosk url
```

It shows the current URL. Paste the new one and press Enter. The screen changes in a few seconds, without a restart.

You can also do it in one line. Put the URL in `"`. Without them, everything after `&` is lost.

```bash
kiosk url "https://example.com/signage"
```

It remembers the last five URLs, and you can choose one on the settings page. `kiosk url back` also goes back to the previous one. You can remove URLs from the list on the settings page.

## Show your own pages from the microSD

If the URL is empty, the kiosk opens the page in the `public_html` folder on the microSD. It works without a network. While `public_html` is empty, a how-to page is shown, so you can hand the device to someone as it is.

1. Turn off the Raspberry Pi and insert the microSD in a computer
2. If you see a drive called `PUBLIC_HTML`, put `index.html` and its images and videos there. If not, use `public_html` in `bootfs`
3. Put the microSD back and switch it on

If the device opens another URL now, switch it with:

```bash
kiosk url -
```

- Delete `index.html` to get the how-to page back
- On devices with `PUBLIC_HTML`, `public_html` in `bootfs` is not used
- In `bootfs`, use only ASCII letters and numbers in file names. Files with other names, such as Japanese ones, cannot be opened. `PUBLIC_HTML` has no such limit
- You can also change the page by writing one line with the URL in `kiosk_url.txt` in `bootfs`
- Pages open at `http://localhost:8080/`. It works only inside the Raspberry Pi. Other devices cannot see it
- To use this from the start, answer `-` when `make-sd.sh` asks for the URL. After writing, it opens the place for your files and waits until you press Enter
- To replace files over SSH, copy them with `sudo` to `/srv/public_html` (`PUBLIC_HTML`) or `/boot/firmware/public_html` (`bootfs`), then reopen the page with `kiosk url -`
- A copied microSD includes your pages too

### Make room for large files

`bootfs` holds about 400 MB in total. For videos and other large files, enter the size of `PUBLIC_HTML` in GB when you make the microSD with `make-sd.sh`. Type only the number. For example, if you answer `16` for a 32 GB card, `PUBLIC_HTML` gets 16 GB and Linux gets the rest, about 15 GB.

| Answer (GB) | Result |
| --- | --- |
| 0 | No separate drive. This is enough if you only open pages from the network. Small pages fit in `bootfs` |
| 1 or more | Makes a drive of that size and gives the rest to Linux. At least 8 GB is kept for Linux. 16 GB is comfortable |

- If you answered `-` for the URL, `make-sd.sh` opens `PUBLIC_HTML` in Finder when it has finished writing, and waits. Put your files there and press Enter, and it ejects the microSD. They are ready from the first boot
- On a card written with Raspberry Pi Imager, the drive is made on the first boot instead. Files you put in `public_html` in `bootfs` before that are moved automatically
- Both Mac and Windows can open it (exFAT). A single file can be larger than 4 GB
- You cannot change the size later. Make the microSD again instead

## Use the Raspberry Pi from a page (API)

JavaScript on the page can read information about the Raspberry Pi and control the screen and volume. Pages in `public_html` can use it without any settings.

```js
const info = await (await fetch("/api/info")).json();
document.title = info.name; // for example, kiosk-1a2b3c

await fetch("/api/screen", {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ on: false }),
});
```

| Read (GET) | Returns |
| --- | --- |
| `/api/info` | `name`, `model`, `language` of the screens, `temperature` (°C), `uptime` (seconds), `storage` free and total (bytes) |
| `/api/id` | `id`: a number for this device that differs for each site. See [below](#tell-devices-apart) |
| `/api/network` | `connected`, `type` (`"wifi"` or `"wired"`), `signal` (%), `ssid`, `ip` |
| `/api/connection` | How well the connection is working, and why it is not. See [below](#check-the-connection) |
| `/api/files` | `files`: what is in `public_html`, with `name`, `folder`, `url`, `type`, `size`, `modified`. For a folder inside it, `/api/files?path=folder`. `free`: [how much more you can save](#save-files), in bytes |
| `/api/screen` | `on`, `width`, `height` |
| `/api/volume` | `level` (0 to 100), `muted` |

| Change (POST) | Send |
| --- | --- |
| `/api/screen` | `{"on": true}` or `{"on": false}`. Any key also turns the screen back on |
| `/api/volume` | `{"level": 30}`, `{"muted": true}`, or both together |

If something goes wrong, it returns `{"error": "reason"}`.

This example shows the photos in `public_html` one after another. Save it as `index.html`.

```html
<!doctype html>
<style>body { margin: 0; background: #000 } img { width: 100vw; height: 100vh; object-fit: contain }</style>
<img>
<script>
  let n = 0;
  async function next() {
    const { files } = await (await fetch("/api/files")).json();
    const photos = files.filter(f => f.type?.startsWith("image/"));
    if (photos.length) document.querySelector("img").src = photos[n++ % photos.length].url;
  }
  next();
  setInterval(next, 10000);
</script>
```

### Save files

A page can write files in the `data` folder of `PUBLIC_HTML`, such as photos, recordings or form entries. They stay when you clear the browser data, and you can open them on a computer from the microSD.

| Send | What it does |
| --- | --- |
| `PUT /api/files?path=data/name` | Saves the body. Replaces a file with the same name, and makes missing folders. Photos and videos can be sent as they are |
| `PUT /api/files?path=data/name/` | Makes a folder when the name ends with `/` |
| `DELETE /api/files?path=data/name` | Deletes a file, or a folder with everything in it |

```js
await fetch("/api/files?path=data/score.json", { method: "PUT", body: JSON.stringify({ best: 120 }) });
const score = await (await fetch("/data/score.json")).json();
```

This example takes photos with the camera and lists them.

```html
<!doctype html>
<video autoplay muted></video>
<button>Take a photo</button>
<div></div>
<script>
  const $ = name => document.querySelector(name);
  async function list() {
    const { files } = await (await fetch("/api/files?path=data/photos")).json();
    $("div").replaceChildren(...(files || []).map(f => Object.assign(new Image(200), { src: f.url })));
  }
  $("button").onclick = async () => {
    const canvas = new OffscreenCanvas($("video").videoWidth, $("video").videoHeight);
    canvas.getContext("2d").drawImage($("video"), 0, 0);
    const photo = await canvas.convertToBlob({ type: "image/jpeg" });
    const saved = await fetch(`/api/files?path=data/photos/${Date.now()}.jpg`, { method: "PUT", body: photo });
    if (!saved.ok) alert((await saved.json()).error);
    list();
  };
  navigator.mediaDevices.getUserMedia({ video: true }).then(camera => $("video").srcObject = camera);
  list();
</script>
```

- You can only write inside `data`. Pages such as `index.html` cannot be changed
- Only your own pages in `public_html` can do this. Other sites cannot write, even if you allow the API. JavaScript that your page loads from elsewhere can also change `data`
- Devices without `PUBLIC_HTML` cannot write. `bootfs` is small, and the device does not start if it is damaged
- A file is swapped in after it is fully written, so the old one is likely to survive if the power goes out
- When less than 100 MB would be left free, nothing is saved and you get `507`
- Use `encodeURIComponent` for names with characters such as `&`. Names cannot start with `.` or contain `: * ? " < > | \`

### Check the connection

`/api/connection` measures the round trip to the router and to the internet, and returns the result as `state`. Use it to show where the problem is when video looks rough or a page is slow.

```js
setInterval(async () => {
  const { state } = await (await fetch("/api/connection")).json();
  document.body.classList.toggle("trouble", !["good", "measuring"].includes(state));
}, 2000);
```

| `state` | Meaning |
| --- | --- |
| `good` | No problem |
| `weak` | The Wi-Fi signal is weak. Move closer to the router or use a cable |
| `unstable` | The signal is strong enough, but the time to the router keeps jumping. Other devices on the same channel are one possible reason |
| `busy` | This device is sending or receiving so much that the connection is clogged |
| `internet` | The router is fine, but the connection beyond it is slow or down |
| `offline` | Not connected to a network |
| `measuring` | Just started. It takes about 5 seconds |

| Also returned | Contents |
| --- | --- |
| `router`, `internet` | Round trips over the last 20 seconds: `latency` is the middle value (ms), `worst` is the slowest, and `loss` is the share with no answer (%). `null` if it does not answer pings |
| `wifi` | `strength` of the signal (dBm, closer to 0 is stronger), and the link speed to `send` and `receive` (Mbps). `null` on a cable |
| `traffic` | How much this device is `send`ing and `receive`ing (kbps) |

- It measures only while you keep asking, and stops after 60 seconds without a request. To keep watching `state`, call it every few seconds
- To measure, it sends about 7 small packets (pings) per second in total to the router and `1.1.1.1`
- `state` is a guide. Check it against the other numbers

### Tell devices apart

`id` from `/api/id` is 32 characters long. The same site on the same device always gets the same value. Use it, for example, to register each device with a service.

- It differs for each site (the `https://example.com` part). Even adding `www.` changes it. Two sites cannot compare values to find out that they are on the same device
- It stays the same when you write the microSD again or reset the device. It changes when you replace the Raspberry Pi. A copied microSD gives a different value in another Raspberry Pi
- The first request after starting can take about a second
- It tells devices apart but does not prove that a device is genuine. Anyone who knows the value can send it from elsewhere. Do not rely on it alone for payments or sensitive data

### From a site on the internet

This is off at first. To turn it on, turn on **Let sites use device info and controls** under **Page to show** on the [settings page](#settings-on-the-tv).

- Any site shown on the screen can use it, even after you change the URL. Turn it off before opening a site you do not trust
- Other sites embedded in the page, such as ads, cannot use it
- Use the full address, such as `http://localhost:8080/api/info`. The site must start with `https://`
- `name`, `ssid` and `ip` are not returned, and `/api/files` is not available
- Files in `public_html` cannot be embedded in other sites either
- Other devices on the same network cannot use it

## Rotate the screen

```bash
kiosk rotate 90     # 0 = landscape / 90 = portrait / 180 = landscape upside down / 270 = portrait upside down
```

## Update

```bash
kiosk update
```

Downloads the latest version, installs it, and restarts. The URL, rotation, resolution, and what pages saved on the device, such as logins, are kept. `kiosk update check` only tells you whether there is a new version.

- Chromium, the browser, is updated too when there is a new version. If both are up to date, nothing happens
- Nothing is updated automatically. Chromium updates include security fixes, so update now and then if the device opens sites on the internet. **Update** on the [settings page](#settings-on-the-tv) shows whether there is a new version

## Copy to more devices

Turn off the kiosk, take out the microSD, and copy the whole card. The new card must be the same size or larger. Raspberry Pi Imager only writes cards and cannot read one, so use one of these:

- **Copy one card at a time**: insert both cards in your computer and use "Clone drive" in [balenaEtcher](https://etcher.balena.io/)
- **Make many cards**: read the card into a file on a Mac first. Then choose that file with "Use custom" in Raspberry Pi Imager and write as many cards as you need. Skip the "Customisation" screens if they appear

To read the card into a file, insert only that card, find its number with `diskutil list`, and replace `disk4` with it in both lines below. The file is as large as the whole card.

```bash
diskutil unmountDisk disk4
sudo dd if=/dev/rdisk4 of=~/kiosk.img bs=4m
```

When you start the copy in another Raspberry Pi, it gets its own name, like `kiosk-1a2b3c`, and new SSH keys, and restarts once by itself.

- A name you gave yourself does not change. Leave the automatic name on the device you copy from
- The keys are new each time the card moves to another Raspberry Pi. If SSH stops with "REMOTE HOST IDENTIFICATION HAS CHANGED", run `ssh-keygen -R name.local` on your Mac

> [!IMPORTANT]
> Every copy contains the Wi-Fi password, the URL, `public_html` and the logins of the pages. To use a different URL on each device, start them and change it one by one with `kiosk url`.

## Undo

```bash
kiosk undo
```

Goes back to the state before the first setup, no matter how many times you updated. The installed packages and fonts, your pages in `public_html`, and the logins used by the kiosk (`~/.config/kiosk-chromium`) stay.

## Troubleshooting

| Problem | What to do |
|---|---|
| You want to see the state | `kiosk status` shows the model, temperature, power, video, camera and recent logs |
| Video or audio breaks up in a call | If the number of dropped UDP packets in `kiosk status` goes up after a call, the device cannot keep up. If it stays 0, suspect the network |
| The camera does not work | If no name is shown under Cameras in `kiosk status`, the Raspberry Pi cannot find it. Plug it directly and fully into a USB port, or use a cable that carries data |
| The page keeps reopening | See the reason with `journalctl -b -t kiosk` |
| The screen is black, or no page appears | Check the network and the URL. The page appears as soon as it can connect |
| Portrait is upside down | `kiosk rotate 270` (if you already use 270, `90`) |
| The remote does not work | Turn on HDMI-CEC in the settings of the TV. Makers use their own names, such as Anynet+, BRAVIA Sync, SimpLink or VIERA Link |
| You want to change the Wi-Fi | Use the [settings page](#settings-on-the-tv) or [`kiosk wifi`](#connect-to-wi-fi) |

Over SSH you can use every command while the kiosk is running.

### Maintenance mode

This opens a command line on the Raspberry Pi itself, for when you cannot log in over SSH.

1. Connect a keyboard and switch on the Raspberry Pi
2. **Hold Esc** until the text screen appears
3. When you are done, type `exit` to return to the kiosk

You can start holding the key while it is still starting. If it does not work, let go once and press again. It is accepted for 20 seconds after the kiosk starts.

## How it works

- **Watchdog**: reopens the browser when it crashes, does not respond for 1 to 2 minutes, or stays on a connection error
- **Startup**: on a Pi 5, the page appears about 21 seconds after a restart. To save time, it skips the wait before the automatic login, loads the browser early, and turns off cloud-init after the setup. It waits up to 60 seconds for the site to respond. After that it opens anyway and shows the page as soon as it can connect
- **Remote (HDMI-CEC)**: sends up, down, left, right, OK (Enter) and Back (Esc) to the page
- **Sound**: a speaker or TV starts at full volume the first time it is connected. The volume keys on a keyboard or remote change it in steps of 5%, and the level is shown at the bottom of the screen for 1.5 seconds (gray while muted). The volume is kept after a restart. Mute is not
- **Power button**: a short press asks first, a long press turns the power off. See [Power button](#power-button)
- **Video**: on either HDMI port, the page always sees 1920×1080, fitted to the screen. See [Screen size](#screen-size)
- **Wi-Fi**: power saving is off, because it causes delays and dropouts
- **Fonts**: Japanese, Korean and Chinese use [Noto CJK](https://github.com/notofonts/noto-cjk), with the right shapes for each language, from thin to black. Emoji are in color
- **`?ip=`**: the IP address of the device is added to the URL as `?ip=`. If there is a `#`, it goes before it

### Screen size

On any screen, the page sees 1920×1080 (1080×1920 in portrait). Design your page for 1920×1080, and you do not need a version for each screen.

| Screen | How it is shown |
| --- | --- |
| Supports Full HD (including 4K screens) | Shown in Full HD as it is |
| Does not support Full HD (such as 1280×720) | Scaled down so that everything fits. From the second start, the startup screen uses that size too |
| Not 16:9 | Scaled so that 1920×1080 always fits. The page sees some extra width or height |

If you connect another screen, it adjusts automatically.

To show text and photos in more detail on a 4K screen, run this on the device. The page still sees 1920×1080, but with twice the detail. It takes more processing, so the standard `fhd` is better for video calls and playback.

```bash
kiosk screen 4k          # show in 4K detail. Same as fhd on a screen that is not 4K
kiosk screen fhd         # back to standard
kiosk screen             # show the current size and scale
```

Your choice is kept after updates and rotation changes.

### Power button

The power button on the remote and the button on the Pi 5 work the same way.

| Action | Result |
| --- | --- |
| Short press | Asks whether to turn off. "Cancel" is selected at first |
| Up, down, left, right and OK while it asks | Choose to cancel or turn off |
| Another short press, or Back (Esc), while it asks | Closes the question. The power stays on |
| Nothing for 10 seconds while it asks | Closes the question. The power stays on |
| Hold for 1.5 seconds | Turns the power off without asking, also while it asks |

If you hold the button on the Pi 5 for about 5 seconds, the power is cut without a proper shutdown. Let go when the screen tells you to.

### Keyboard

Keys on a connected keyboard cannot break the display. They still reach the page, so shortcuts made by the page work.

| Keys | Result |
| --- | --- |
| Letters, arrows, Enter, Esc, Tab, Back | Work as usual |
| Volume up, down, mute | Change the volume of the Raspberry Pi. They do not reach the page |
| Copy, paste, cut, select all, undo, redo (Ctrl+C, V, X, A, Z, Y) | Work as usual |
| Browser shortcuts such as Ctrl+W, Ctrl+T, Ctrl+R, Ctrl+P, F5, F11, F12, Alt+← | Reach the page. The browser ignores them |
| Menu key, right click | Reach the page. The browser menu does not open |
| Switching to a text console, such as Ctrl+Alt+F2 | Does nothing |
| Sleep and restart keys | Do nothing |
| Power key | Same as the [power button](#power-button) |

The following are not blocked. In a place where anyone can touch the device, do not connect a keyboard, or cover the USB ports.

- The [settings page](#settings-on-the-tv), opened with five presses of Back or Esc
- [Maintenance mode](#maintenance-mode), opened by holding Esc during startup
- Pulling out the power or other cables
- The emergency keys of Linux (Alt+SysRq)
- The first second or so after a page starts to open, and while an error is shown because the page could not be opened
