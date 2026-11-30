Exchange Admin (portable)

Run it
  Double-click "Exchange Admin". Nothing needs installing: PowerShell 7 and the
  Exchange Online and ImportExcel modules are sealed inside the app, so it runs straight
  from this drive or from wherever you copy it (Applications, ~/Applications, Desktop).
  Needs an Apple silicon Mac with macOS 13 or later. On an Intel Mac it uses that Mac's
  own PowerShell 7 if installed.

Where your data goes
  Nothing is stored on this drive. On each Mac the app keeps:
  • workbooks in ~/Documents/Exchange Admin (empty ones are created the first time)
  • the activity log and Excel reports in ~/Library/Application Support/Exchange Admin
  To bring your workbooks to another Mac, copy the ~/Documents/Exchange Admin folder.

On someone else's Mac
  Sign in with your own admin account and quit the app when you're done; quitting signs
  you out of Exchange Online. Eject the drive before unplugging it.

If the app says it has been modified, this copy was changed or damaged. Don't use it;
make a fresh copy with App/Native/portable.sh.
