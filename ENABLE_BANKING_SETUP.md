# Connect your bank to Sprout with Enable Banking

Sprout reads your balance and payments through **Enable Banking**, a service that connects apps to European banks.
Each person sets up their own free access once. It takes about 10 minutes.

- You log in on your bank's own page. Sprout never sees your bank password.
- Sprout only asks to **read** your accounts. It can't move money.
- Your key stays on your own phone (the iPhone Keychain or Android's secure storage). Nothing is sent to the Sprout developer.

---

## 1. Create your Enable Banking account

1. Go to **https://enablebanking.com** and open the **Control Panel** (sign in).
2. Enter your email address. Enable Banking emails you a link: open it and you're signed in. There's no password to choose.

## 2. Register your own application

1. In the Control Panel menu, choose **API applications**.
2. Under "Add a new application", choose **Production**, not Sandbox. Sandbox only shows test banks.
3. Leave the private key setting as it is, so your browser creates the key.
4. Fill in the form:

   | Field | What to enter |
   |---|---|
   | Application name | `My personal budget` (anything works) |
   | Redirect URL (**must match exactly**) | `https://localhost:5173/api/enablebanking/callback` |
   | Privacy policy URL and terms of service URL | `https://example.com` |
   | Data protection email | your own email address |

   The privacy policy and terms URLs aren't checked when you only connect your own accounts.

5. Tap **Register**. A key file ending in **`.pem`** is saved to your Downloads.
   **This file is like a password. Don't send it to anyone or upload it anywhere.**
6. Copy the **Application ID** shown for your new application. It looks like `12345678-90ab-cdef-1234-567890abcdef`.

## 3. Link your bank account to the application

Your new application says **Inactive**. Linking your own account switches it on.

1. Next to your application, choose **Activate by linking accounts**.
2. Pick your bank and log in as you normally do.
3. Select **every account you want to see in Sprout**, and confirm. Accounts you don't link here can't be read later.
4. Check that the application now says **Active**.

## 4. Add your key to Sprout

### iPhone
1. Save the `.pem` file to the **Files** app (AirDrop it to yourself, or use iCloud Drive).
2. Open Sprout. On the Welcome screen tap **Set up bank access**, or later go to **Settings → Bank → Set up bank access**.
3. Paste your **Application ID**, tap **Choose the key file (.pem)** and pick the file.
4. Sprout checks the key with Enable Banking. When it says "Bank access is set up", you can delete the `.pem` file from Files.

### Android
Open **Settings → Bank access** in Sprout and follow the steps on screen. It asks for the same Application ID and `.pem` file.

## 5. Connect your bank in Sprout

1. Go to **Settings → Connect a bank**.
2. Choose your bank and log in once more. The first login told Enable Banking the account is yours. This one lets Sprout read it.
3. The bank's page closes by itself and Sprout loads your transactions.

Access lasts up to **180 days** (some banks allow less). When it runs out, Sprout tells you to connect again.
Banks only allow a few automatic updates a day, so Sprout syncs at most every 6 hours.

---

## If something goes wrong

| Message | What to do |
|---|---|
| "Application isn't active" | Do step 3 again and check that the website says **Active**. |
| "This account isn't linked" | Link that account in step 3, then connect again in step 5. |
| "The redirect URL doesn't match" | Copy the redirect URL from step 2 into your application exactly. Every character counts. |
| "The application ID should look like…" | Copy the Application ID again from the Control Panel, with no spaces. |
| "iOS couldn't read that key" | Choose the `.pem` file Enable Banking downloaded, not a renamed or opened copy. |
| Your bank isn't in the list | Sprout lists banks in Germany. Check that your bank supports Enable Banking in its Control Panel. |

## Keep it private

- Never commit or share your `.pem` file, `.env` file, or any `sprout-transfer*.json` file. They contain your key.
- To stop Sprout's access, swipe left on the account in **Settings → Bank** and tap **Disconnect**, or remove the application in the Enable Banking Control Panel.
