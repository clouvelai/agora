import React, { useState, useEffect } from 'react'

export default function EvolutionCountdown({ deadline = null, phase = 'simulation', streamMode = false }) {
  const [remaining, setRemaining] = useState(null)

  useEffect(() => {
    if (!deadline || phase !== 'evolution') {
      setRemaining(null)
      return
    }

    const update = () => {
      const ms = new Date(deadline).getTime() - Date.now()
      setRemaining(Math.max(0, Math.floor(ms / 1000)))
    }

    update()
    const interval = setInterval(update, 1000)
    return () => clearInterval(interval)
  }, [deadline, phase])

  if (phase !== 'evolution' || remaining === null) return null

  const minutes = Math.floor(remaining / 60)
  const seconds = remaining % 60
  const timeStr = `${minutes}:${String(seconds).padStart(2, '0')}`
  const isUrgent = remaining <= 10

  return (
    <div className={`${streamMode ? 'p-2' : 'px-6 py-3'} text-center`}>
      {!streamMode && (
        <h3 className="text-xs uppercase tracking-wider text-slate-400 mb-1">Evolution Window</h3>
      )}
      <div
        className={`font-mono font-bold ${streamMode ? 'text-4xl' : 'text-5xl'}
          ${isUrgent ? 'text-rose-400 animate-pulse' : 'text-amber-400'}`}
      >
        {timeStr}
      </div>
      <div className={`text-xs uppercase tracking-wider mt-1 ${streamMode ? 'text-slate-300' : 'text-slate-400'}`}>
        Evolution Phase
      </div>
    </div>
  )
}
