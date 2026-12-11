# Sprout (bring your own bank keys)

A copy of Sprout with no personal data, keys or bank sessions built in. Everyone connects their own bank
through their own Enable Banking account.

**Connecting your bank:** see [ENABLE_BANKING_SETUP.md](ENABLE_BANKING_SETUP.md) for a step-by-step guide.

## Get Enable Banking details
1. Sign up at https://enablebanking.com and open the Control Panel.
2. Create an application. Pick **Production** to see a real bank (Sandbox gives test banks).
   Redirect URL: `https://localhost:5173/api/enablebanking/callback`
3. Download the private key (`.pem`) and copy the application ID.
4. Activate the application by linking your own accounts in the Control Panel.

## iPhone (Sprout.xcodeproj)
Open `Sprout.xcodeproj`, choose your own Team under Signing & Capabilities (and change the bundle ID
`local.sprout.public` if Xcode asks), then run it. On first launch: **Set up bank access**. Enter the
application ID and choose the `.pem` file (save it to Files first). The key is kept in the Keychain. Then
use Settings → Connect a bank.

Optional Google sign-in backup: add your own `GoogleService-Info.plist` to `Sprout/Setup/`.

## Android (SproutAndroid)
Open it in Android Studio and run it. Settings → Bank access asks for the same ID and key.

## Mac + Python engine (campus-cash)
```
cd campus-cash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
cp .env.example .env   # fill in ENABLEBANKING_APP_ID
# put your enablebanking.pem next to app.py
```
The Mac app looks for this folder at `~/Sprout/campus-cash`. You can pick a different folder in its Settings.

Never commit `.env`, `*.pem` or `sprout-transfer*.json`: they hold your keys.
