import React from 'react'

export default function ScoreBar({ agentA, agentB, controlA = 50, controlB = 50, streamMode = false }) {
  const nameA = agentA?.name || 'Agent A'
  const nameB = agentB?.name || 'Agent B'

  return (
    <div className={`w-full ${streamMode ? 'px-4 py-2' : 'px-6 py-3'}`}>
      <div className="flex items-center justify-between mb-1">
        <span className={`font-bold ${streamMode ? 'text-lg' : 'text-sm'} text-cyan-400`}>
          {nameA} — {controlA}%
        </span>
        <span className="text-xs text-slate-400 uppercase tracking-wider">Hill Control</span>
        <span className={`font-bold ${streamMode ? 'text-lg' : 'text-sm'} text-rose-400`}>
          {controlB}% — {nameB}
        </span>
      </div>
      <div className="flex h-4 rounded-full overflow-hidden bg-slate-800 border border-slate-700">
        <div
          className="bg-gradient-to-r from-cyan-500 to-cyan-400 transition-all duration-500"
          style={{ width: `${controlA}%` }}
        />
        <div
          className="bg-gradient-to-l from-rose-500 to-rose-400 transition-all duration-500"
          style={{ width: `${controlB}%` }}
        />
      </div>
    </div>
  )
}
