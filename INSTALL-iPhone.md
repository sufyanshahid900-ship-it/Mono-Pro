# Mono Internet – iPhone app: build and install without the App Store

iPhone apps can only be built on a Mac with Apple's tools. Pick ONE way:

- **Way A – No Mac (Windows PC + free GitHub):** GitHub builds the app in the cloud, Sideloadly installs it.
- **Way B – You have a Mac:** build and install with Xcode.
- **Way C – Paid Apple Developer account ($99/year):** installs that last 1 year.

With a free Apple ID (Ways A and B) the app **stops opening after 7 days** and must be re-installed
(one click in Sideloadly / Xcode). A free Apple ID can have up to 3 such apps at a time.

---

## Way A – No Mac (Windows PC)

### 1. Build the app on GitHub (free)
1. Create a free account at **github.com**.
2. Click **+ → New repository** → name it `MonoInternet-iOS` → choose **Private** → **Create repository**.
3. Click **uploading an existing file**, drag in everything from this folder
   (`project.yml`, `INSTALL-iPhone.md` and the whole `MonoInternet` folder) → **Commit changes**.
4. Add the build recipe (the hidden `.github` folder often doesn't upload by dragging):
   - Open the **Actions** tab → **set up a workflow yourself**.
   - Name the file `build-ios.yml`, delete what is in the box, and paste the full contents of
     `.github/workflows/build-ios.yml` from this folder → **Commit changes**.
5. In the **Actions** tab, open **Build iPhone app** → **Run workflow** → **Run workflow**.
6. Wait about 5–10 minutes for the green tick. Open the finished run, scroll to **Artifacts**
   and download **MonoInternet-iPhone**. Unzip it: you get **MonoInternet-unsigned.ipa**.

### 2. Install it on the iPhone with Sideloadly (free)
1. On the PC install **iTunes** and **iCloud** from apple.com (the website versions, not the Microsoft Store ones).
2. Install **Sideloadly** from **sideloadly.io**.
3. Connect the iPhone with a cable, unlock it and tap **Trust This Computer**.
4. Open Sideloadly → drag in **MonoInternet-unsigned.ipa** → type your **Apple ID** email → **Start**.
   Enter your Apple ID password and the 2-factor code when asked.
   (A second, spare Apple ID is a good idea for this.)
5. On the iPhone:
   - **Settings → General → VPN & Device Management** → tap your Apple ID → **Trust**.
   - iOS 16 or newer: **Settings → Privacy & Security → Developer Mode → On**, restart, confirm **Turn On**.
6. Open **Mono Internet**.

**Every 7 days:** connect the iPhone and press **Start** again in Sideloadly with the same Apple ID
(your settings stay). Sideloadly can also refresh it automatically over Wi‑Fi while the PC is on.

---

## Way B – You have a Mac
1. Install **Xcode** from the Mac App Store and open it once.
2. In Terminal: `brew install xcodegen` (install Homebrew from brew.sh first if needed).
3. In Terminal, go to this folder and run: `xcodegen generate`
4. Open **MonoInternet.xcodeproj**.
5. Click the **MonoInternet** project → **Signing & Capabilities** →
   - **Team:** add / choose your Apple ID,
   - **Bundle Identifier:** change it to something unique, e.g. `com.yourname.monointernet`.
6. Connect the iPhone, choose it at the top of Xcode, press **▶ Run**.
7. On the iPhone: Trust the developer and turn on Developer Mode (same as Way A, step 2.5).

---

## Way C – Paid Apple Developer account ($99/year)
- **Ad Hoc:** register each iPhone's ID (up to 100 iPhones) in your developer account, export the
  app from Xcode as **Ad Hoc**, and install the `.ipa` (with Sideloadly, Apple Configurator, or a
  download link). Works for **1 year**, no 7‑day re-install.
- **TestFlight (internal testers):** upload from Xcode and add people from your team as internal
  testers – no App Store review needed, installs last 90 days per build.

---

## What the iPhone version does
Same screen and rules as the Android app: welcome screen, mini browser, the two URLs
(switching only on errors, each time in a new private/incognito page), desktop mode,
green / yellow / red line, 1s / 3s / 5s / 7s buttons and 1–100s slider, START / STOP, data saver.

## iPhone limits (Apple rules, not fixable in the app)
- **Background:** iPhones pause apps shortly after they are minimized. The app plays silent audio
  to stay awake so reloading can continue, but iOS can still stop it (for example when another
  app plays sound, in Low Power Mode, or after a long time). For truly non-stop use, keep the app
  open — the screen stays on automatically while it is running.
- No auto-start after the iPhone restarts, and no STOP button in notifications.
