import React from 'react'

export default function GenomeDiff({ diffA = [], diffB = [], agentA, agentB }) {
  const nameA = agentA?.name || 'Agent A'
  const nameB = agentB?.name || 'Agent B'

  const renderDiff = (diffs, label) => (
    <div className="flex-1 min-w-0">
      <h4 className="text-xs uppercase tracking-wider text-slate-400 mb-2">{label}</h4>
      {diffs.length === 0 ? (
        <p className="text-slate-500 text-sm">No changes</p>
      ) : (
        <table className="w-full text-sm">
          <thead>
            <tr className="text-slate-400 text-xs">
              <th className="text-left py-1 pr-2">Field</th>
              <th className="text-left py-1 pr-2">Old</th>
              <th className="text-left py-1">New</th>
            </tr>
          </thead>
          <tbody>
            {diffs.map((d, i) => (
              <tr key={i} className="border-t border-slate-700">
                <td className="py-1 pr-2 font-mono text-slate-300">{d.field}</td>
                <td className="py-1 pr-2 text-rose-400 font-mono">{String(d.old_value)}</td>
                <td className="py-1 text-emerald-400 font-mono">{String(d.new_value)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  )

  return (
    <div className="px-6 py-3">
      <h3 className="text-xs uppercase tracking-wider text-slate-400 mb-2">Genome Changes</h3>
      <div className="flex gap-6">
        {renderDiff(diffA, nameA)}
        {renderDiff(diffB, nameB)}
      </div>
    </div>
  )
}
