# Faro for iPhone and iPad

Open the sites on your Mac, look at them on a real device, and write down what to fix. Each note goes to the project's folder with a screenshot, ready for Claude Code.

You build and install it yourself: there is no App Store version.

## Using it

- **Sites.** Tap one to open it. A stopped site shows its last screenshot and its notes, with a button to start it on the Mac. Running sites have a Stop button.
- **New Note.** Type or dictate, then send. The screenshot, page and width go along by themselves.
- **Mark**, in a new note: tap each thing that's wrong on the screenshot and say what it is.
- **iPad.** Phone width (402) and tablet width (834) side by side. They follow each other from page to page.
- **More than one Mac?** Add each one from the ⋯ menu, and switch there. Each has its own sites and notes, and a waiting note only goes to the Mac it was written for.
- **Mac asleep?** Notes wait on the device and are sent when the Mac is back and the app is open.

On the Mac, choose **Copy for Claude** next to a site's notes, and paste it into Claude Code in that project. Notes are Markdown files in the project's `.faro/notes` folder, which git ignores (through `.git/info/exclude`, so the project doesn't change). Fixed ones move to `.faro/done`.

## Installing

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and Tailscale on both the Mac and the device.

1. Change `DEVELOPMENT_TEAM` in `project.yml` to your own team.
2. `cd ios && xcodegen`, open `Faro.xcodeproj`, and run it on your device.
3. In Faro on the Mac, open Settings and turn on **Phone page**. Scan the code with the device's camera, then tap **Use this Mac in the Faro app**.

For a Mac you only reach over SSH, copy `Faro.app` to its Applications folder and run `/Applications/Faro.app/Contents/MacOS/Faro --turn-on-phone-page`. It prints the address to enter in the app. Tailscale has to be running there, with someone logged in.

## Tests

The UI tests use a real Mac. They write a note, wait for it to arrive, and mark it done:

```sh
TEST_RUNNER_FARO_MAC=https://my-mac.example.ts.net:8443 TEST_RUNNER_FARO_SITE=my-site \
  xcodebuild -project Faro.xcodeproj -scheme Faro -destination 'platform=iOS Simulator,name=iPhone 17' test
```
