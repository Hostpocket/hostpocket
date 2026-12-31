# Shot list: real-device clips for the website

The website has a "Real use" section that stays hidden until it has real
content. Fill it by adding files and listing them in
`web/public/media/real/real.json`, then deploy the site.

## How to film (iPhone)
- Screen recording or a second phone filming your hand. Portrait, 9:16.
- 5–12 seconds each, no sound needed (they play muted, looping).
- Export H.264 .mp4 under ~4 MB (Photos → Share → Save to Files, or
  `ffmpeg -i in.mov -vf scale=720:-2 -c:v libx264 -crf 28 -an out.mp4`).
- Poster: one frame as .webp (`ffmpeg -i out.mp4 -frames:v 1 out.webp`).

## The six clips
1. **Type on the Mac from the phone**: portrait trackpad, Mac keyboard pops
   up when you tap a text field, type a line.
2. **Quick Open**: tap 🔍, type an app name, it opens on the Mac.
3. **App keys**: in Chrome on the Mac, tap Reload and New tab chips.
4. **Landscape**: turn the phone, whole screen as trackpad, swipe 3 fingers
   for Mission Control.
5. **Agent asks, you answer**: lock-screen notification "Muse needs your
   OK", tap, Allow.
6. **Switch window**: Actions → Switch window → one tap.

## real.json
```json
{
  "clips": [
    { "src": "/media/real/type.mp4", "poster": "/media/real/type.webp", "label": "Typing on the Mac from an iPhone" }
  ],
  "words": [
    { "text": "Exact words someone wrote, with their permission.", "name": "Name or @handle", "url": "https://link-to-the-post" }
  ]
}
```
Only real quotes, with the person's permission and a link to where they
said it. Never write quotes yourself.
