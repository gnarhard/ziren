# DESIGN.md: ziren.gnarhard.com

How the website looks. The app's rules are in `../ios/CLAUDE.md` ("Look: black-figure pottery"), and the site follows them.

## Overview

The page is an Attic vase: black figures on bright clay. It is a stack of full-width bands, clay and black glaze in turn. The change of colour is the divider, so there are no rules, cards in rows, gradients, or shadows between sections.

One thing is loud: the frieze in the hero. It is the real five-note hum, drawn from the starter library, and one tap plays it. Everything around it stays quiet.

## Colours

| Name | Hex | Use |
|---|---|---|
| clay | `#D9A060` | The ground, and the ground of every app screenshot |
| glaze | `#1A1612` | Bands, figures, and text on clay |
| cream | `#F4EAD8` | Text on glaze, and the figure being sung |
| tan | `#CDA57A` | Quieter text on glaze |
| bark | `#4A2E14` | Quieter text on clay |
| bright clay | `#F2B56A` | Actions on glaze. Nothing else |
| added red | `#A34A36` | Figures already sung. Nothing else |
| incision | `#9A6A3E` | The fine line just inside a black figure's edge |

On clay, the main action is a glaze pill with cream text.

## Type

- Cormorant Garamond Bold for headings, tracked slightly tight. Hero 52 to 104px at line height 0.92, section headings 40 to 64px at 1.
- Manrope Medium for text at 17px on 1.6, Bold for names and buttons. No line longer than about 65 characters.
- Sentence case everywhere. No small capitals or labels above headings.
- Both fonts are the app's own, cut down with `scripts/webfont.mjs`.

## Layout

- Content is 1120px wide at most, with 24px at the sides. Text is set left.
- Bands have 96px above and below, 64px on a phone.
- A band with a screenshot is two columns, and one column under 800px. Screenshots stand alone, with room around them.
- A routine's frieze is as wide as its number of exercises, on one scale, so a longer warm up looks longer.
- Greek key runs above and below a playing frieze, as in the app. Each warm up has the same frame, one above the other.

## Motion

Only what answers a tap: figures change colour, and the dot follows the note. Nothing moves on load or on scroll.

## Words

Plain, short sentences, with a comma before the last item of a list. Every claim must be true of the app in the App Store.
