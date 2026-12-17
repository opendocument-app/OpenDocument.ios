# In-App Events

An In-App Event is a card on the App Store for something that happens for a
while, such as a major update. One folder per event, named after the version
it is for.

- `copy.json`: the event name, short description and long description in every
  store language. Both apps share the name and the short description. The long
  description differs, because new documents are a Pro feature.
- `event.json`: the rest of what App Store Connect asks for: the badge, the
  reference name, the dates and the two apps.
- `media/<app>/<locale>/`: the card (16:9) and the details page (9:16). Not
  committed: the release run draws them from the captures of its
  `screenshots_from_run` and keeps them as the `event-media` artifact. A release
  of an event version without one warns and draws nothing.

```sh
scripts/store_event.py check                   # lengths and words the store refuses
python3 -m pip install -r scripts/requirements.txt
scripts/store_event.py media --locales all     # locally, after a capture run, see ../screenshots
```

Apple's rules, from App Store Connect Help (December 2026): name up to 30
characters in title case, short description up to 50 and long description up
to 120, both in sentence case. No prices and no claims such as "the best".
Pictures from 1920×1080 (card) and 1080×1920 (details) up to twice that, JPEG
or PNG. No text, logos, borders or gradients in them: Apple puts the name and
description over the lower part and adds its own gradient. An event runs for
at most 31 days and can be shown up to 14 days before it starts.

Nothing here is uploaded by a lane. The event is made by hand in App Store
Connect, for each app.
