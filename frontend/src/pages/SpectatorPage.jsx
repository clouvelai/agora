import React, { useEffect, useState, useCallback } from 'react'
import { useParams, useSearchParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import ScoreBar from '../components/ScoreBar'
import RoundTimeline from '../components/RoundTimeline'
import GenomeDiff from '../components/GenomeDiff'
import EventLog from '../components/EventLog'
import EvolutionCountdown from '../components/EvolutionCountdown'
import MatchHeader from '../components/MatchHeader'

/**
 * Flatten a nested object into dot-notation keys.
 * e.g. {a: {b: 1}} → {"a.b": 1}
 */
function flattenObj(obj, prefix = '') {
  const result = {}
  for (const [k, v] of Object.entries(obj)) {
    const key = prefix ? `${prefix}.${k}` : k
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      Object.assign(result, flattenObj(v, key))
    } else {
      result[key] = v
    }
  }
  return result
}

/**
 * Compute genome diffs between two genome_json snapshots.
 * Returns [{field, old_value, new_value}, ...]
 */
function computeGenomeDiff(prev, curr) {
  if (!prev || !curr) return []
  const flatPrev = flattenObj(prev)
  const flatCurr = flattenObj(curr)
  const diffs = []
  for (const key of new Set([...Object.keys(flatPrev), ...Object.keys(flatCurr)])) {
    const oldVal = flatPrev[key]
    const newVal = flatCurr[key]
    if (JSON.stringify(oldVal) !== JSON.stringify(newVal)) {
      diffs.push({ field: key, old_value: oldVal ?? '—', new_value: newVal ?? '—' })
    }
  }
  return diffs
}

export default function SpectatorPage() {
  const { matchId } = useParams()
  const [searchParams] = useSearchParams()
  const streamMode = searchParams.get('stream') === 'true'

  const [match, setMatch] = useState(null)
  const [rounds, setRounds] = useState([])
  const [events, setEvents] = useState([])
  const [controlA, setControlA] = useState(50)
  const [controlB, setControlB] = useState(50)
  const [phase, setPhase] = useState('simulation')
  const [evolutionDeadline, setEvolutionDeadline] = useState(null)
  const [diffA, setDiffA] = useState([])
  const [diffB, setDiffB] = useState([])

  const extractEvents = useCallback((roundsData) => {
    const allEvents = []
    for (const r of roundsData) {
      const roundEvents = r.report_json?.events ?? []
      for (const ev of roundEvents) {
        allEvents.push({
          ...ev,
          round: ev.round ?? r.round_num,
        })
      }
    }
    return allEvents
  }, [])

  const fetchGenomes = useCallback(async (agentAId, agentBId) => {
    if (!agentAId || !agentBId) return
    const { data } = await supabase
      .from('genome_history')
      .select('agent_id, round_num, genome_json')
      .eq('match_id', matchId)
      .order('round_num', { ascending: true })
    if (!data || data.length === 0) return

    // Group by agent, sorted by round_num
    const byAgent = {}
    for (const row of data) {
      const aid = row.agent_id
      if (!byAgent[aid]) byAgent[aid] = []
      byAgent[aid].push(row)
    }

    // Compute diff between last two snapshots for each agent
    for (const [aid, snapshots] of Object.entries(byAgent)) {
      if (snapshots.length < 2) continue
      const prev = snapshots[snapshots.length - 2].genome_json
      const curr = snapshots[snapshots.length - 1].genome_json
      const diff = computeGenomeDiff(prev, curr)
      if (aid === agentAId) setDiffA(diff)
      else if (aid === agentBId) setDiffB(diff)
    }
  }, [matchId])

  const handleRoundUpdate = useCallback((payload) => {
    const newRound = payload.new
    if (!newRound) return

    setRounds((prev) => {
      const exists = prev.find((r) => r.round_num === newRound.round_num)
      if (exists) {
        return prev.map((r) => r.round_num === newRound.round_num ? newRound : r)
      }
      return [...prev, newRound]
    })

    if (newRound.agent_a_control_pct != null) setControlA(newRound.agent_a_control_pct)
    if (newRound.agent_b_control_pct != null) setControlB(newRound.agent_b_control_pct)

    const roundEvents = newRound.report_json?.events ?? []
    if (roundEvents.length > 0) {
      const transformed = roundEvents.map((ev) => ({
        ...ev,
        round: ev.round ?? newRound.round_num,
      }))
      setEvents((prev) => [...prev, ...transformed])
    }
  }, [])

  useEffect(() => {
    let agentAId = null
    let agentBId = null

    const fetchMatch = async () => {
      const { data } = await supabase
        .from('matches')
        .select('*, agent_a:agents!agent_a_id(name, elo), agent_b:agents!agent_b_id(name, elo)')
        .eq('id', matchId)
        .single()
      if (data) {
        setMatch(data)
        agentAId = data.agent_a_id
        agentBId = data.agent_b_id
      }
    }

    const fetchRounds = async () => {
      const { data } = await supabase
        .from('rounds')
        .select('*')
        .eq('match_id', matchId)
        .order('round_num', { ascending: true })
      if (data) {
        setRounds(data)
        const latest = data[data.length - 1]
        if (latest) {
          if (latest.agent_a_control_pct != null) setControlA(latest.agent_a_control_pct)
          if (latest.agent_b_control_pct != null) setControlB(latest.agent_b_control_pct)
        }
        setEvents(extractEvents(data))
      }
    }

    const init = async () => {
      await fetchMatch()
      await fetchRounds()
      if (agentAId && agentBId) {
        await fetchGenomes(agentAId, agentBId)
      }
    }
    init()

    // Realtime subscription for rounds
    const roundsChannel = supabase.channel(`match-rounds:${matchId}`)
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'rounds',
        filter: `match_id=eq.${matchId}`,
      }, (payload) => {
        handleRoundUpdate(payload)
        // Re-fetch genomes when a new round appears
        if (agentAId && agentBId) {
          fetchGenomes(agentAId, agentBId)
        }
      })
      .subscribe()

    // Realtime subscription for match status updates
    const matchChannel = supabase.channel(`match-status:${matchId}`)
      .on('postgres_changes', {
        event: 'UPDATE',
        schema: 'public',
        table: 'matches',
        filter: `id=eq.${matchId}`,
      }, (payload) => {
        if (payload.new) {
          setMatch((prev) => prev ? { ...prev, ...payload.new } : payload.new)
        }
      })
      .subscribe()

    return () => {
      supabase.removeChannel(roundsChannel)
      supabase.removeChannel(matchChannel)
    }
  }, [matchId, handleRoundUpdate, extractEvents, fetchGenomes])

  const agentA = match?.agent_a ?? null
  const agentB = match?.agent_b ?? null
  const currentRound = rounds.length > 0 ? rounds.length - 1 : 0

  if (streamMode) {
    return (
      <div className="w-[1920px] h-[1080px] bg-black text-white relative overflow-hidden">
        {/* ScoreBar — top */}
        <div className="absolute top-0 left-0 right-0">
          <ScoreBar
            agentA={agentA}
            agentB={agentB}
            controlA={controlA}
            controlB={controlB}
            streamMode
          />
        </div>

        {/* EvolutionCountdown — top-right */}
        <div className="absolute top-16 right-4">
          <EvolutionCountdown
            deadline={evolutionDeadline}
            phase={phase}
            streamMode
          />
        </div>

        {/* EventLog — bottom-left */}
        <div className="absolute bottom-4 left-4 w-[500px]">
          <EventLog events={events} streamMode />
        </div>
      </div>
    )
  }

  return (
    <div className="min-h-screen bg-slate-900">
      <MatchHeader
        agentA={agentA}
        agentB={agentB}
        terrain={match?.terrain_seed != null ? `Seed ${match.terrain_seed}` : undefined}
        roundCount={rounds.length}
        totalRounds={match?.round_count || 0}
      />

      <ScoreBar
        agentA={agentA}
        agentB={agentB}
        controlA={controlA}
        controlB={controlB}
      />

      <EvolutionCountdown deadline={evolutionDeadline} phase={phase} />

      <div className="border-t border-slate-700">
        <RoundTimeline rounds={rounds} currentRound={currentRound} />
      </div>

      <div className="border-t border-slate-700">
        <GenomeDiff diffA={diffA} diffB={diffB} agentA={agentA} agentB={agentB} />
      </div>

      <div className="border-t border-slate-700">
        <EventLog events={events} />
      </div>

      {!match && (
        <div className="px-6 py-12 text-center text-slate-500">
          Loading match {matchId}...
        </div>
      )}
    </div>
  )
}
