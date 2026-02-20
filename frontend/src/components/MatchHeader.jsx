import React from 'react'

export default function MatchHeader({ agentA, agentB, terrain, roundCount = 0, totalRounds = 0 }) {
  const nameA = agentA?.name || 'Agent A'
  const nameB = agentB?.name || 'Agent B'
  const eloA = agentA?.elo != null ? Math.round(agentA.elo) : '—'
  const eloB = agentB?.elo != null ? Math.round(agentB.elo) : '—'

  return (
    <div className="px-6 py-4 border-b border-slate-700 flex items-center justify-between">
      <div className="flex items-center gap-3">
        <div className="text-cyan-400 font-bold text-lg">{nameA}</div>
        <div className="text-slate-500 text-sm">Elo {eloA}</div>
      </div>

      <div className="text-center">
        <div className="text-xs uppercase tracking-wider text-slate-400">
          {terrain || 'Unknown Terrain'}
        </div>
        <div className="text-sm text-slate-300 font-mono">
          Round {roundCount} / {totalRounds}
        </div>
      </div>

      <div className="flex items-center gap-3">
        <div className="text-slate-500 text-sm">Elo {eloB}</div>
        <div className="text-rose-400 font-bold text-lg">{nameB}</div>
      </div>
    </div>
  )
}
