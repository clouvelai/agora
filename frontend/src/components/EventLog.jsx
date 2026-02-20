import React, { useRef, useEffect } from 'react'

const EVENT_COLORS = {
  skill_activation: 'text-purple-400',
  knockback: 'text-orange-400',
  hill_capture: 'text-emerald-400',
  damage: 'text-rose-400',
  default: 'text-slate-300',
}

export default function EventLog({ events = [], streamMode = false }) {
  const scrollRef = useRef(null)

  useEffect(() => {
    if (scrollRef.current) {
      scrollRef.current.scrollTop = scrollRef.current.scrollHeight
    }
  }, [events])

  const maxHeight = streamMode ? 'max-h-[300px]' : 'max-h-[240px]'

  return (
    <div className={`${streamMode ? 'p-2' : 'px-6 py-3'}`}>
      {!streamMode && (
        <h3 className="text-xs uppercase tracking-wider text-slate-400 mb-2">Event Log</h3>
      )}
      <div
        ref={scrollRef}
        className={`${maxHeight} overflow-y-auto space-y-1 font-mono text-sm`}
      >
        {events.length === 0 ? (
          <p className="text-slate-500">Waiting for events...</p>
        ) : (
          events.map((event, i) => {
            const color = EVENT_COLORS[event.type] || EVENT_COLORS.default
            return (
              <div key={i} className={`${color} leading-tight`}>
                <span className="text-slate-500 mr-2">
                  {event.round != null ? `R${event.round}` : '--'}
                </span>
                {event.description || event.type}
              </div>
            )
          })
        )}
      </div>
    </div>
  )
}
