FRIED FOOD POS — ANDROID INSTALLABLE WEB APP

FILES
- index.html: POS application
- manifest.webmanifest: install/app metadata
- sw.js: offline caching service worker
- icon-192.png and icon-512.png: app icons

IMPORTANT
A Progressive Web App must be hosted on an HTTPS website to be installable from Chrome.
Opening index.html directly from a phone's file manager will let you test some features, but
will not enable proper installation or offline service-worker support.

PUBLISHING
1. Upload the contents of this folder (not the enclosing folder) to an HTTPS static host.
2. Open the resulting HTTPS website in Chrome on Android.
3. Tap Chrome's ⋮ menu, then "Install app" or "Add to Home screen".
4. Confirm. The POS icon will appear on your home screen.

DATA
Sales, inventory, shifts and uploaded photos are stored in this browser's local storage.
They do not automatically sync to another phone. Use Export sales to CSV regularly.
Do not clear Chrome site data unless you have backed up your records.
