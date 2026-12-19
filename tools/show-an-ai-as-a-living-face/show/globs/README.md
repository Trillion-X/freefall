# Globs

Avatars that say everything with two black eyes. Every glob is one flat colour, follows the
cursor, blinks, breathes, squishes when pressed and moves smoothly between twelve emotions.

`globs.js` is the whole engine: one file, no dependencies. Keep it next to whichever wrapper
you use.

## HTML (any site)

```html
<kl-glob name="nimbus" emotion="happy" color="#4c9bff" style="width: 96px"></kl-glob>

<script type="module">
  import { defineGlobElement } from "./globs.js";
  defineGlobElement();
</script>
```

Change `emotion` with `el.setAttribute("emotion", "sad")`, or call `el.react("love")`,
`el.blink()` and `el.lookAt(x, y)`.

## React

```tsx
import Glob from "./Glob";

<Glob name="nimbus" emotion={saving ? "sleepy" : "happy"} size={96} />
```

Take a `ref` for one-off moments: `ref.current.react("surprised")`, `.blink()`, `.lookAt(x, y)`.

## Vue

```vue
<Glob name="nimbus" :emotion="saving ? 'sleepy' : 'happy'" :size="96" />
```

Through a template ref: `.react()`, `.blink()`, `.lookAt()`.

## Svelte 5

```svelte
<Glob name="nimbus" emotion={saving ? "sleepy" : "happy"} size={96} />
```

Through `bind:this`: `.react()`, `.blinkNow()`, `.lookAt()`.

## Plain JavaScript

```js
import { createGlob } from "./globs.js";

const glob = createGlob(document.querySelector("#avatar"), { glob: "peak", emotion: "happy" });
glob.setEmotion("love");
glob.react("surprised", 1200); // shows it for a moment, then goes back
glob.destroy();
```

## Options

| Option    | Default    | What it does |
| --------- | ---------- | ------------ |
| `name`    | `"nimbus"` | Which glob: `drip`, `peak`, `nimbus`, `orb`, `pill`, `clover`, `hex`, `ember`, `boo`, `tile`, `lime`, `cub`, `ninja`, `kit`, `pup`, `zorp`, `waddle`, `bolt`, `hop` or `imp`. (`glob` in `createGlob`, which also takes a custom body.) |
| `emotion` | `"neutral"`| `neutral`, `happy`, `laughing`, `love`, `wink`, `surprised`, `confused`, `suspicious`, `sleepy`, `sad`, `worried`, `angry`. Changes are animated. |
| `color`   | its own    | The glob's one flat colour, as `#rrggbb`. Changes wash over in place. A colour too dark for the black eyes is lifted to the nearest tint that keeps them legible. |
| `follow`  | `"cursor"` | What the eyes follow: `"cursor"`, `"none"` (idle glances), or a CSS selector, like the field someone is typing in. |
| `blink`   | `true`     | Natural blinks. |
| `breathe` | `true`     | A slow breath while idle. |
| `press`   | `true`     | Squish when pressed. |
| `still`   | `false`    | No motion at all: a static avatar. |
| `label`   | `"Nimbus, happy"` | Accessible name. Pass `""` if the glob is purely decorative. |
| `size`    | `96`       | Width and height (wrappers). With `<kl-glob>`, use CSS `width`. |

Globs respect `prefers-reduced-motion`: they stay calm, with no breathing, bouncing or blinks.

## Ideas

- **Forms:** `follow="#email"` while typing, `react("sad")` on an error, `"happy"` on success.
- **Loading:** `"sleepy"` while waiting, `react("surprised")` when it's done.
- **Empty states and onboarding:** a still glob, a wink when someone finishes a step.

## Static images

`globSvg(GLOBS[0], "happy", 512)` returns a standalone SVG string for any glob and emotion.
The Globs gallery on Kliourr also downloads ready-made SVG and PNG files.
