// The words follow an equalizer curve, worked out as the app works it out. Nothing here makes a sound.
import {letters, curves} from './letters.js'

const RATE = 48000, LOW = -6, HIGH = 11, POINTS = 101
const words = Object.keys(letters)
const svg = document.querySelector('.stage svg'), inputs = [...document.querySelectorAll('.stage input')]
const row = document.querySelector('.sounds'), band = document.querySelector('.band')
const still = matchMedia('(prefers-reduced-motion: reduce)')
const paths = words.map(() => svg.appendChild(document.createElementNS('http://www.w3.org/2000/svg', 'path')))

/** The gain in dB of one filter at a frequency: the app's filters, from the RBJ cookbook. */
function filter(kind, frequency, gain, q) {
  const A = 10 ** (gain / 40), w = 2 * Math.PI * frequency / RATE, c = Math.cos(w), alpha = Math.sin(w) / (2 * q), s = 2 * Math.sqrt(A) * alpha
  const side = kind === 'low' ? 1 : -1
  const [b0, b1, b2, a0, a1, a2] = kind === 'peak'
    ? [1 + alpha * A, -2 * c, 1 - alpha * A, 1 + alpha / A, -2 * c, 1 - alpha / A]
    : [A * (A + 1 - side * (A - 1) * c + s), side * 2 * A * (A - 1 - side * (A + 1) * c), A * (A + 1 - side * (A - 1) * c - s),
       A + 1 + side * (A - 1) * c + s, -side * 2 * (A - 1 + side * (A + 1) * c), A + 1 + side * (A - 1) * c - s]
  return at => {
    const v = 2 * Math.PI * at / RATE, size = (x, y, z) => (x + y * Math.cos(v) + z * Math.cos(2 * v)) ** 2 + (y * Math.sin(v) + z * Math.sin(2 * v)) ** 2
    return 10 * Math.log10(size(b0, b1, b2) / size(a0, a1, a2))
  }
}

const hertz = share => 20 * 1000 ** share
const centres = words.map((_, i) => (i + .5) / words.length)
const kinds = [['low', 160, .7], ['peak', 632, .55], ['high', 2500, .7]]

/** The curve through three levels, one at the middle of each word. */
function through(levels) {
  const gains = [...levels]
  const sum = at => kinds.reduce((all, [kind, f, q], i) => all + filter(kind, f, gains[i], q)(at), 0)
  for (let round = 0; round < 12; round++) centres.forEach((c, i) => { gains[i] = Math.max(-16, Math.min(16, gains[i] + levels[i] - sum(hertz(c)))) })
  return Array.from({length: POINTS}, (_, i) => sum(hertz(i / (POINTS - 1))))
}

let shown = curves.Flat, name = 'Bass', frame

function draw() {
  const {width, height} = svg.getBoundingClientRect(), gap = width * .024, each = (width - gap * 2) / 3
  const base = height * -LOW / (HIGH - LOW)
  const top = x => {
    const at = Math.max(0, Math.min(1, x / width)) * (POINTS - 1), i = Math.min(Math.floor(at), POINTS - 2)
    return Math.max(base * .16, Math.min(height * 1.04, base + height / (HIGH - LOW) * (shown[i] + (shown[i + 1] - shown[i]) * (at - i))))
  }
  svg.setAttribute('viewBox', `0 0 ${width} ${height}`)
  words.forEach((word, i) => {
    const place = (x, y) => { const px = i * (each + gap) + x * each; return px.toFixed(1) + ' ' + (height - y * top(px)).toFixed(1) }
    let path = '', a = [0, 0], start = a
    for (const [kind, ...p] of letters[word]) {
      if (kind === 'M') { path += 'M' + place(...p); a = start = p }
      else if (kind === 'C') { for (let k = 1; k <= 8; k++) { const t = k / 8, s = 1 - t, m = n => s ** 3 * a[n] + 3 * s * s * t * p[n] + 3 * s * t * t * p[2 + n] + t ** 3 * p[4 + n]; path += 'L' + place(m(0), m(1)) } a = p.slice(4) }
      else {   // a straight side bends with the curve too
        const b = kind === 'Z' ? start : p
        for (let k = 1; k <= 10; k++) path += 'L' + place(a[0] + (b[0] - a[0]) * k / 10, a[1] + (b[1] - a[1]) * k / 10)
        if (kind === 'Z') path += 'Z'; else a = b
      }
    }
    paths[i].setAttribute('d', path)
  })
}

const levelAt = (curve, share) => curve[Math.round(share * (POINTS - 1))]

/** Swings to a curve at the app's speed: 0.45 s, with a little bounce. */
function go(target) {
  cancelAnimationFrame(frame)
  const from = shown, begun = performance.now(), speed = 2 * Math.PI / .45, damp = .75, ring = speed * Math.sqrt(1 - damp * damp)
  const step = now => {
    const t = (now - begun) / 1000, rest = Math.exp(-damp * speed * t), left = rest * (Math.cos(ring * t) + damp * speed / ring * Math.sin(ring * t))
    const done = still.matches || t > 1.2
    shown = done ? target : target.map((v, i) => v + (from[i] - v) * left)
    draw()
    inputs.forEach((input, i) => { input.value = levelAt(shown, centres[i]) })
    if (!done) frame = requestAnimationFrame(step)
  }
  frame = requestAnimationFrame(step)
}

const buttons = Object.keys(curves).map(sound => {
  const button = document.createElement('button')
  button.type = 'button'
  button.textContent = sound
  button.onclick = () => { name = sound; mark(); go(curves[sound]) }
  row.append(button)
  return button
})

function mark() {
  buttons.forEach(button => button.setAttribute('aria-pressed', button.textContent === name))
  inputs.forEach(input => input.setAttribute('aria-valuetext', `${Number(input.value).toFixed(1)} dB`))
}

inputs.forEach(input => input.addEventListener('input', () => {
  cancelAnimationFrame(frame)
  name = null
  shown = through(inputs.map(i => Number(i.value)))
  mark()
  draw()
}))

new ResizeObserver(draw).observe(svg)
mark()
go(curves.Bass)
