# DuoMac

Control your Mac from your iPhone or iPad by voice, by light touch, by resting the pointer, or by turning your head. Free, with no account and no tracking.

**This is an early version.** It can see and control your whole Mac, one person has tested it, and nobody has independently reviewed its security. Please read "Before you start".

## Why this exists

I'm disabled, and ordinary keyboards and voice control don't work well for me.

So I made DuoMac with help from AI. I'm sharing it for anyone who has the same trouble.

## What it does

- **Learns how you say commands.** You say each one a few times, your way. It compares you only with yourself, so your speech doesn't need to sound typical.
- **Clicks without pressing.** Rest the pointer and it clicks by itself. You choose how long.
- **Clicks by name.** Say "click Save" and it looks for the Save button.
- **Moves by head turning.** Turn your head a little and the pointer drifts that way.
- **Magnifies.** Up to 12 times, following the pointer, with a large bright ring around it.
- **Reads aloud** what the pointer is on.
- **Uses big, high-contrast keys** in six color themes.
- **Works with one hand.** The buttons move to your left or right side. "Steadier touch" ignores brushes and accidental double presses.
- **Is easier on light-sensitive eyes.** "Softer light" calms the colors and darkens and warms the Mac's picture. It can also turn white windows dark.
- **Has one-tap shortcuts** for copy, paste, highlight, drag, screenshot and more.
- **Changes layout** when an iPhone Duo is folded, opened, held like a book or closed.

## Before you start

- **Anyone who has your pairing code and can reach your Mac can control it.** Treat the code like a password.
- A misheard command or an accidental click could press the wrong thing. Keep your work saved, and be careful with banking.
- Your voice examples stay on your phone. Other speech is handled by Apple's speech recognition. If your phone can't do that by itself for your language, Apple's servers process it.
- There is no warranty. See [SECURITY.md](SECURITY.md) for how it's protected and what isn't.

## What you need

- A Mac with Apple silicon that can run Xcode 27.1 or later
- An iPhone or iPad with iOS 26 or iPadOS 26 or later. It was designed for iPhone Duo, and that's the only real device it has been tested on. iPad has only been tried in Apple's simulator.
- A free Apple Account

**The 7-day limit:** with a free Apple Account, Apple makes the phone app stop opening after 7 days. Connect your iPhone or iPad and do Part 3 again. Your voice training stays if you don't delete the app. A paid Apple developer account avoids this.

This part is hard if typing hurts. If you can, ask someone to do the setup with you.

## Set it up

### Part 1: Get ready

1. Install Xcode from the Mac App Store. Open it once and accept the terms.
2. On this page, choose Code, then Download ZIP. Open the ZIP file.
3. Open `DuoMac.xcodeproj`.
4. Choose DuoMac at the top of the left sidebar. Choose the Signing & Capabilities tab.
5. Under Targets, choose DuoMac. Next to Team, add your Apple Account and choose it.
6. Under Targets, choose DuoMac Helper. Choose the same Team.

### Part 2: Mac helper

1. At the top of the window, choose DuoMac Helper, then My Mac. Press the Run button.
2. If your Mac asks for your password for "codesign", type it and choose Always Allow.
3. The helper opens. Its icon is in the Dock. Control-click the icon, choose Options, then Show in Finder.
4. Quit the helper. Drag it from that Finder window to Applications, and open it from there.
5. Choose Allow Screen Recording, and turn on DuoMac Helper.
6. Allow it to control your Mac. In System Settings, open Privacy & Security. The page has a different name on each version of macOS:
   - macOS 27.3 or later: System & App Protection Override. Press the plus button and add DuoMac Helper.
   - macOS 27.0 to 27.2: Device Control and Data Access
   - macOS 26 or earlier: Accessibility
7. Quit the helper and open it again.

### Part 3: iPhone or iPad app

These steps say iPhone. They're the same on an iPad.

1. Connect your iPhone with a cable. Unlock it and choose Trust.
2. On the iPhone, open Settings, then Privacy & Security, then Developer Mode. Turn it on. The phone restarts.
3. In Xcode, at the top of the window, choose DuoMac, then your iPhone. Press the Run button.
4. The first time, the iPhone won't open the app. Open Settings, then General, then VPN & Device Management. Choose your Apple Account, then Trust.
5. Open DuoMac on the iPhone, and allow it to use the local network.

### Part 4: Pair them

1. Keep both on the same Wi-Fi.
2. On the Mac, choose Copy pairing code.
3. On the iPhone, choose Paste pairing code, then Pair. If that doesn't work, point the Camera app at the square code on the Mac.

You can pair an iPhone and an iPad with the same code. Only one controls the Mac at a time. Whichever you opened last takes over, and you can tap the other's screen to switch back.

## Teach it your voice

In DuoMac, choose the gear, then Teach it my voice, then Teach the rest, hands-free.

It asks for each command five times. Say it however it comes out. Any sound works if you make it about the same way each time. A command starts working after two examples. You can stop and carry on later.

## Things to say

- **Click:** click, double click, right click, click Save, select word
- **Move:** move left, move up a little, scroll down, scroll up
- **Edit:** copy, paste, undo, select all, highlight, drag, drop
- **Type:** start typing, stop typing, new line, scratch that, press command S
- **See:** zoom in, zoom out, read this, full screen, show keyboard
- **Numbers:** show numbers, then say a number to click it, or tap near it. Hide numbers
- **The web:** find a teddy bear on Amazon, go to wikipedia.org, search for the weather. It opens the page. You choose and buy
- **Without speaking:** if speaking is hard, choose Talk, then Write a request, and type any of these
- **Pages and emails:** read this page, sum this up. Summing up happens on your device and needs Apple Intelligence. It can make mistakes, so check anything important
- **Ask:** what happened, yes, no, cancel
- **My phrases:** choose Talk, then My phrases, or say "my phrases". Tap one to say it aloud or type it
- **Speak for me:** say, then the words you want your iPhone or iPad to say aloud
- **Hard days:** hard day, normal day
- **Help:** call for help
- **Other:** open Safari, screenshot, stop listening, help

## By touch

- Slide on the picture to move the pointer. Tap to click. Press and hold to right-click. Pinch to zoom.
- To scroll: choose Shortcuts, then Scroll up or Scroll down.
- To drag: put the pointer on something, choose Drag, slide, then choose Drop. You don't need to keep your finger down.
- To highlight: put the pointer at the start, choose Highlight, then tap where it should end.
- For other shortcuts: tap command, shift, option or control. It stays on. Then tap the letter.

## Settings that may help

Choose the gear in DuoMac.

- **Light sensitivity:** turn on Softer light. You can also say "softer light" or "normal light".
- **Hands:** choose left hand or right hand only. Turn on Steadier touch if your hands shake or brush the screen.
- **Seeing:** change the colors, the magnification and the size of the pointer ring.

- **Hard day:** one button, or say "hard day". It gives you softer light, steadier touch, big keys and more time to speak. Nothing clicks by itself. Say "normal day" to get your own settings back.
- **One sound, many steps:** put several steps behind one word, hum or other sound, such as opening Mail and starting a message.
- **Call for help:** messages one person you trust. You tap Send, or DuoMac sends it for you after 5 seconds through Apple's Shortcuts app, with time to cancel. It is not an emergency service, so call your local emergency number in an emergency. This part is new, so send a test message before you rely on it.
- **Remind me to rest:** a spoken reminder after 10 to 120 minutes of use. It never interrupts you, and it is off until you turn it on.
- **Ask before I click:** asks yes or no before clicking things like Send, Delete or Buy. It checks the button's name, so it can't catch buttons without one, and it doesn't check keys such as Return.
- **Open my mouth to click:** works with the head pointer. It learns how your mouth rests first, so keep it relaxed for the first few seconds.
- **Share or load a setup:** pass your settings, routines and corrected words to another device. It never includes your pairing code or voice recordings. Routines can contain words you typed, so check them first.

## What it can't do

- Understand spoken commands in other languages. Commands are in English. Typing by voice uses your device's language, and you can teach it any sound for a command.
- Learn your speech for free typing. It learns commands and your corrections. Typing by voice uses Apple's recognition.
- Eye control.
- Play your Mac's sound, or show a second screen.
- Work when the Mac is asleep, locked or logged out.

## Away from home

Install Tailscale on the Mac and your iPhone or iPad, sign in to both with the same account, then pair again. This hasn't been tested yet. Don't open a port on your router.

## Help and license

Problems and ideas are welcome under Issues. Please never post your pairing code. See [CONTRIBUTING.md](CONTRIBUTING.md).

DuoMac is free under the [MIT License](LICENSE). It isn't made or approved by Apple.
