# Selling Exchange Admin (owner's guide)

This is how the Free + Pro model works, and what to set up before taking money.

## The model

| Plan | Price | What's included |
|---|---|---|
| **Free** | $0, no time limit | Groups, Microsoft 365 groups, mailbox and calendar access, mailboxes, contacts, offboarding, activity log, CSV export |
| **Pro** | $49 per admin per year | Everything in Free, plus Mail troubleshooting, Advanced management, Excel/CSV import, Excel reports |
| **Pro Team** | $149 per year, up to 5 admins | Pro for a small IT team |

- **Trial:** 14 days of Pro, started from the app, with no card required.
- **Changing prices or the Pro list:**
  - **Prices:** edit `App/Native/Sources/Store.swift`.
  - **Which tool areas are Pro:** edit `$script:ProCategories` in `App/Engine.ps1`, or set `Pro = $true` on a single task.
  - Then rebuild.

## How license keys work
- **What a key is:** `XA1.<payload>.<signature>`. The payload holds the buyer's name, email, plan, seats and expiry. It's signed with Ed25519.
- **Where the signing key lives:** only in your Mac's login Keychain, as the item "Exchange Admin license signing". It isn't in this repo.
- **What the app holds:** only the public key, in `Sources/License.swift`. It checks keys offline, so it never contacts a licensing server. That keeps the security story simple: the app only talks to Microsoft.
- **When a key expires:** its Pro tools lock, and the Free tools keep working.

```bash
App/Native/Licensing/license.sh issue --name "Contoso Ltd" --email it@contoso.com --plan team --seats 5 --months 12
```

```bash
App/Native/Licensing/license.sh verify XA1.…
```

**Back up the signing key now.** In Keychain Access, find "Exchange Admin license signing", show the password and store it in your password manager. If it's lost, you can't issue keys that existing copies accept.

## Launch checklist (things only you can do)
1. **Apple Developer Program**, $99 a year (developer.apple.com).
   - It lets you sign and notarize the app, so buyers don't get "unidentified developer" warnings. A paid app needs this.
   - Then package with:
     ```bash
     App/Native/package.sh --sign "Developer ID Application: Your Name (TEAMID)" --notarize PROFILE
     ```
2. **A store that acts as merchant of record**, such as Paddle or Lemon Squeezy. It handles cards, sales tax/VAT, invoices for companies, and refunds, for about 5% + 50¢ a sale.
   - Create two yearly subscription products, Pro and Pro Team, priced as above.
   - Put the checkout link in `Store.purchaseURL`, then rebuild.
3. **Key delivery.** To start, issue keys by hand when a sale email arrives; it takes a minute per order. Later, a small webhook (for example a Cloudflare Worker holding the signing key as a secret) can sign and email keys automatically.
4. **A support email address** (`Store.supportEmail`) and a simple website or landing page with pricing, screenshots and the download.
5. **Legal:** have a lawyer review `EULA.md`, and decide whether to sell as yourself or through an LLC. The app makes changes in customers' tenants, so the liability limits matter.
6. **The name:** "Exchange" is a Microsoft trademark. Before marketing, rename the product to something of your own, keeping "for Exchange Online" as a description.

## Where buyers come from
- **Mac-using IT admins and MSPs:** r/sysadmin, r/Office365 and r/msp, MacAdmins Slack, Product Hunt, and Setapp.
- **Your pitch:** preview-before-apply, an infosec-friendly design (no ports, no telemetry, offline licensing) and bulk tools from spreadsheets.
- **Windows:** most Exchange admins use Windows. The browser version (`App/Server.ps1`) already runs there, so a packaged Windows edition is the biggest way to grow later.
