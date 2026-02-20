import React, { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'

export default function LeaderboardPage() {
  const [agents, setAgents] = useState([])
  const [loading, setLoading] = useState(true)

  const fetchLeaderboard = async () => {
    const { data } = await supabase
      .from('agents')
      .select('*')
      .eq('is_active', true)
      .order('elo', { ascending: false })
    if (data) setAgents(data)
    setLoading(false)
  }

  useEffect(() => {
    fetchLeaderboard()
    const interval = setInterval(fetchLeaderboard, 30000)
    return () => clearInterval(interval)
  }, [])

  return (
    <div className="min-h-screen bg-slate-900">
      <div className="max-w-4xl mx-auto px-6 py-8">
        <h1 className="text-2xl font-bold text-slate-100 mb-6">AGORA Leaderboard</h1>

        {loading ? (
          <p className="text-slate-500">Loading...</p>
        ) : agents.length === 0 ? (
          <p className="text-slate-500">No agents ranked yet.</p>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs uppercase tracking-wider text-slate-400 border-b border-slate-700">
                <th className="py-3 pr-4">Rank</th>
                <th className="py-3 pr-4">Agent</th>
                <th className="py-3 pr-4">Elo</th>
                <th className="py-3 pr-4">W / L / D</th>
                <th className="py-3">Last Match</th>
              </tr>
            </thead>
            <tbody>
              {agents.map((agent, i) => (
                <tr key={agent.id || i} className="border-b border-slate-800 hover:bg-slate-800/50">
                  <td className="py-3 pr-4 font-mono text-slate-400">{i + 1}</td>
                  <td className="py-3 pr-4 font-bold text-slate-200">{agent.name}</td>
                  <td className="py-3 pr-4 font-mono">
                    <span className="text-amber-400">{Math.round(agent.elo)}</span>
                    {agent.elo_confidence != null && (
                      <span className="text-slate-500 ml-1">
                        &plusmn;{Math.round(agent.elo_confidence)}
                      </span>
                    )}
                  </td>
                  <td className="py-3 pr-4 font-mono text-slate-300">
                    <span className="text-emerald-400">{agent.wins ?? 0}</span>
                    {' / '}
                    <span className="text-rose-400">{agent.losses ?? 0}</span>
                    {' / '}
                    <span className="text-slate-400">{agent.draws ?? 0}</span>
                  </td>
                  <td className="py-3 text-slate-400 text-xs">
                    {agent.last_match_at
                      ? new Date(agent.last_match_at).toLocaleString()
                      : '—'}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </div>
  )
}
