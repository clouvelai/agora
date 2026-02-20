import React from 'react'

export default function RoundTimeline({ rounds = [], currentRound = 0 }) {
  return (
    <div className="px-6 py-3">
      <h3 className="text-xs uppercase tracking-wider text-slate-400 mb-2">Round Timeline</h3>
      <div className="flex items-center gap-1 overflow-x-auto">
        {rounds.map((round, i) => {
          const isActive = i === currentRound
          const aPct = round.agent_a_control_pct ?? 0
          const bPct = round.agent_b_control_pct ?? 0
          let winner = null
          if (aPct > bPct + 1) winner = 'A'
          else if (bPct > aPct + 1) winner = 'B'
          else winner = 'draw'

          let bgColor = 'bg-slate-700'
          if (winner === 'A') bgColor = 'bg-cyan-500'
          else if (winner === 'B') bgColor = 'bg-rose-500'
          else if (winner === 'draw') bgColor = 'bg-yellow-500'

          return (
            <div
              key={round.round_num ?? i}
              className={`flex-shrink-0 w-8 h-8 rounded flex items-center justify-center text-xs font-mono
                ${bgColor} ${isActive ? 'ring-2 ring-white' : ''}`}
              title={`Round ${i + 1}: ${winner}`}
            >
              {i + 1}
            </div>
          )
        })}
        {rounds.length === 0 && (
          <span className="text-slate-500 text-sm">No rounds completed</span>
        )}
      </div>
    </div>
  )
}
