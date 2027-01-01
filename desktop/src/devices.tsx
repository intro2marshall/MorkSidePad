import { useId } from 'react'

const gradients = [
  ['#080f35', '#283ea3', '#31c9fb'], ['#045bea', '#55dcff', '#6e99ff', '#2242b6'],
  ['#142d91', '#0861f2', '#53cfee', '#142998'], ['#0c1552', '#1d45c9', '#65eafa', '#4293ed'],
  ['#89caff', '#145cd4', '#0c2082', '#253db7'], ['#07144c', '#0d329f', '#1f80fd', '#6ae1ef'],
  ['#1340af', '#2f87fd', '#88f2fc'], ['#021550', '#113da7', '#4dd8ef'],
]
const sunset = [
  ['#15143a', '#6650af', '#ffab96'], ['#2e3aa6', '#9181ff', '#e3a2d4', '#ed7461'],
  ['#30217d', '#424cc3', '#cc80e4', '#ff926d'], ['#232165', '#6343bd', '#fcc4ed', '#da6e98'],
  ['#efb6f5', '#9e54c2', '#3a359d', '#6557bd'], ['#150e53', '#342674', '#8742cc', '#ffa1b3'],
  ['#5744b0', '#9162dc', '#ffb498'], ['#271165', '#6844b2', '#ff8ac1'],
]
const curves = [
  'M-1 0H201', 'M-1 6C79 -10 93 103 201 15', 'M-1 31C135 17 84 153 201 -8',
  'M-1 72C80 143 126 26 201 3', 'M-1 114C116 90 82 18 201 14',
  'M-1 125C110 73 142 -8 201 27', 'M-1 141C108 67 137 104 201 65',
  'M-1 153C95 101 112 143 201 83',
]
const angles = [-28, 34, -17, -38, 66, 33, -17, -24]

function Screen({laptop = false}: {laptop?: boolean}) {
  const id = useId().replace(/[^a-zA-Z0-9]/g, '')
  return (
    <g transform={laptop ? 'translate(20 5) scale(1.1 1.128)' : 'translate(5.5 5.5) scale(.995 .992)'}>
      <defs>
        <clipPath id={id + 'clip'}><rect width="200" height="125" rx={laptop ? 5 : 7}/></clipPath>
        {(laptop ? sunset : gradients).map((colors, i) => {
          const angle = angles[i]! * Math.PI / 180
          const c = Math.cos(angle), v = Math.sin(angle)
          const half = 100 * Math.abs(c) + 62.5 * Math.abs(v)
          return <linearGradient key={i} id={id + i} gradientUnits="userSpaceOnUse"
            x1={100 - half*c} x2={100 + half*c} y1={62.5 - half*v} y2={62.5 + half*v}>
            {colors.map((color, j) => <stop key={j} offset={j / (colors.length - 1)} stopColor={color}/>)}
          </linearGradient>
        })}
      </defs>
      <g clipPath={'url(#' + id + 'clip)'}>
        {curves.map((path, i) => <path key={i} d={path + 'L201 160H-1Z'} fill={'url(#' + id + i + ')'}/>)}
      </g>
    </g>
  )
}

export function Tablet({selected = false}: {selected?: boolean}) {
  return <svg viewBox="-1 -1 212 137" aria-hidden="true" className="tablet">
    {selected && <rect x="-4" y="-4" width="218" height="143" rx="15" stroke="#5aaaff" strokeWidth="2.5" fill="none"/>}
    <rect width="210" height="135" rx="11.5" fill="#090a0c" stroke="#858c9b" strokeWidth="1.3"/>
    <Screen/>
    <circle cx="105" cy="2.9" r="0.85" fill="#414563"/>
  </svg>
}

export function Laptop() {
  return <svg viewBox="0 -1 260 157" aria-hidden="true" className="laptop">
    <rect x="15" width="230" height="151" rx="9" fill="#0a0a0d" stroke="#96949e" strokeWidth="1.5"/>
    <Screen laptop/>
    <rect x="115" y="3" width="30" height="6" rx="2" fill="#090909"/>
    <rect y="149" width="260" height="5" rx="2" fill="#acb1c2"/>
    <rect x="3" y="152" width="254" height="3" rx="2" fill="#7a8190"/>
    <rect x="110" y="149" width="40" height="2" rx="1" fill="#656878"/>
  </svg>
}

export function Mark() {
  return <svg width="34" height="24" viewBox="0 0 34 24" aria-hidden="true" className="mark">
    <g fill="none" stroke="currentColor" strokeLinecap="round" strokeWidth="2">
      <path d="M5 19V5.5Q5 3.5 7 3.5H25Q27 3.5 27 5V5.5M2 19H13"/>
      <rect x="16" y="8" width="16" height="12.5" rx="2"/>
      <path d="M22 18.1H26" strokeWidth="1.15"/>
    </g>
    <path d="M6 18V5H26V6H19Q13.5 6 13.5 10V18Z" fill="currentColor" opacity=".23"/>
    <rect x="17" y="9" width="14" height="10" rx="1.5" fill="currentColor" opacity=".22"/>
  </svg>
}
