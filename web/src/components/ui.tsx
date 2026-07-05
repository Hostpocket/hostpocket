import type { ReactNode } from 'react'
import { scrollToTarget } from '../lib/scroll'

/* ---------- Eyebrow ---------- */

export function Eyebrow({ children }: { children: ReactNode }) {
  return <span className="eyebrow">{children}</span>
}

/* ---------- Buttons ---------- */

interface ButtonProps {
  children: ReactNode
  href?: string
  variant?: 'primary' | 'ghost'
  onClick?: () => void
}

export function Button({ children, href, variant = 'primary', onClick }: ButtonProps) {
  const className = `btn btn--${variant}`
  if (href?.startsWith('#')) {
    return (
      <a
        className={className}
        href={href}
        onClick={(e) => {
          e.preventDefault()
          scrollToTarget(href)
        }}
      >
        {children}
      </a>
    )
  }
  if (href) {
    return (
      <a className={className} href={href} target="_blank" rel="noreferrer">
        {children}
      </a>
    )
  }
  return (
    <button type="button" className={className} onClick={onClick}>
      {children}
    </button>
  )
}

/* ---------- State chip ---------- */

type AgentState = 'running' | 'needs' | 'idle'

const CHIP_LABEL: Record<AgentState, string> = {
  running: 'RUNNING',
  needs: 'NEEDS YOUR CALL',
  idle: 'IDLE',
}

export function StateChip({ state }: { state: AgentState }) {
  return (
    <span className={`chip chip--${state}`}>
      <span className="chip__dot" />
      {CHIP_LABEL[state]}
    </span>
  )
}

/* ---------- Glass card ---------- */

interface GlassCardProps {
  children: ReactNode
  className?: string
}

export function GlassCard({ children, className = '' }: GlassCardProps) {
  return <div className={`glass ${className}`.trim()}>{children}</div>
}
