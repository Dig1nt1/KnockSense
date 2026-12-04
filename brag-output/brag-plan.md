# KnockSense — brag plan

## Answers
- **What is it?** A free Mac menu-bar app that turns knocks on your MacBook into actions.
- **Who is it for?** Mac users who want to pause music, switch windows or lock the screen without reaching for the keyboard.
- **What sets it apart?** The input is your knuckles. The app hears a knock through the Mac's own case and microphones. Nothing is recorded.
- **Most impressive claim:** "Knock on your Mac. It does the rest." Two knocks play your music, three open Mission Control, four lock the screen.
- **Visual hook:** a spreadsheet, the website's own look. Two knocks send blue ripples through the cells, and the formula bar reads `=KNOCK(2) → ▶︎ Play / Pause`. **The music starts because you knocked twice.**
- **Real UI to show:**
  - the website's spreadsheet chrome: title bar, toolbar, fx bar, column and row headers, sheet tabs;
  - the hero demo screen;
  - the knock-pattern table;
  - the app's real menu, taken from the CI snapshot of the actual SwiftUI view;
  - the Laptop Guard phone alert;
  - the new K mark.
- **Tone:** `polished` with a little playfulness. It should look calm and clean like the site: grey grid, ink type and one accent colour, Knock Blue #1F6FEB.
- **Share caption:** "Knock twice on your MacBook and the music plays. KnockSense is a free menu-bar app that turns knocks into shortcuts."

## Angle
The whole video happens inside the KnockSense spreadsheet. The camera never leaves it. Cells, formulas and sheet tabs carry the story, and **every cut is a knock**: each scene change starts with a blue ripple through the grid on the beat.

## Visual identity
- **Colours** (from `docs/index.html`): sheet #F0F0F0, cells #FAFAFA, grid lines #E1E1E1, ink #141414, muted #6B6B6B, Knock Blue #1F6FEB, selection red #E5372B, demo screen #22252F → #0E0F13.
- **Fonts:** Geist for headlines and UI, Geist Mono for cells and formulas. These are the site's own fonts, loaded locally.
- **Frame:** 1280×720 CSS px rendered at 1.5× = 1920×1080, 30 fps. The row height is 24 px, as on the site.

## Music
- 96 BPM, so one beat is 0.625 s and one bar is 2.5 s. 20 s = 32 beats = 8 bars. Every cut lands on a beat.
- Original lo-fi groove in C major: electric-piano chords, round bass, soft kick, rimshot and hats, plus a bell melody in the middle.
- Chords: Fmaj7 | Em7 | Dm7 | Cmaj7 | Fmaj7 | Dm7–G13 | Cmaj9 (rings out).
- The knock sounds are the hero sound effect. They're woody, tuned to the key, and sit in the same reverb as the music.

## Storyboard (beats from 0, 1 beat = 0.625 s)
| # | Time | Beats | Scene | On screen | Sound |
|---|---|---|---|---|---|
| 1 Hook | 0.000–3.125 | 0–5 | Empty sheet | Quiet grid with a red selection on F9. **Knock** at 0.625: ripple, fx bar `=KNOCK(1)`. **Knock** at 1.25: a bigger ripple, `=KNOCK(2) → ▶︎ Play / Pause`, "knock knock" pill. "Knock on your Mac." settles at 1.7 and holds. | Two room knocks, then the music starts at 1.875 (beat 3) with a soft pad swell into the groove. |
| 2 Reveal | 3.125–6.250 | 5–10 | Hero | Ripple cut. The K mark draws in, the headline moves up, "It does the rest." settles at 3.6, and the dark demo screen slides in (2 dots lit, ▶︎ Play / Pause, beat bars bouncing to the music). | Groove; knock accent on the cut. |
| 3 Highlight 1 | 6.250–10.625 | 10–17 | Tab → **Knocks** | Title "Count the knocks. Pick the action." The table rows land one per beat (2 → Play/Pause, 3 → Mission Control, 4 → Lock Screen, 2 · lid → Screenshot); dots fill and the row selection follows. The fx bar types each formula. | Soft knock ticks matching each row's count, under the bell melody. |
| 4 Highlight 2 | 10.625–13.750 | 17–22 | Tab → **Menu bar** | "Lives in your menu bar." / "Learns your knock." A Mac menu bar strip shows the K icon; its dots pulse on the knock, and the **real app menu** drops in as an inserted image with selection handles. | Knock on the icon, soft "pop" when the menu opens. |
| 5 Highlight 3 | 13.750–16.875 | 22–27 | Tab → **Laptop Guard** | "Leave your Mac. Keep an eye on it." A checklist ticks in (photo, siren, iPhone alert). Phone object; the Laptop Guard notification slides in at 14.4. | Notification chime tuned to the chord. |
| 6 Outro | 16.875–20.000 | 27–32 | Tab → **KnockSense** | Cells clear. Knock knock (16.875, 17.1875), then a big ripple. The K mark pops in at 17.5 with "KnockSense", "Knock on your Mac. It does the rest." and "Free for macOS · dig1nt1.github.io/KnockSense". | Drums stop and a Cmaj9 chord rings out on 17.5, fading to 20.0. |

Durations: 3.125 + 3.125 + 4.375 + 3.125 + 3.125 + 3.125 = **20.0 s**.

## Readability check
- Each scene's main line settles within about 0.5 s of the cut and holds at least 0.3 s per word: "Knock on your Mac." gets 1.4 s; "It does the rest." 2.6 s; the table title 3.9 s; "Lives in your menu bar." 2.8 s; the Guard title 2.6 s; the outro 2.5 s.

## Privacy
The menu snapshot is CI's render with demo log lines ("2 knocks → Play / pause", "Laptop Guard off"). It contains no personal data. The phone alert uses the website's sample copy.
