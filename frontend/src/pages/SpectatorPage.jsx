import React, { useEffect, useState, useCallback } from 'react'
import { useParams, useSearchParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import ScoreBar from '../components/ScoreBar'
import RoundTimeline from '../components/RoundTimeline'
import GenomeDiff from '../components/GenomeDiff'
import EventLog from '../components/EventLog'
import EvolutionCountdown from '../components/EvolutionCountdown'
import MatchHeader from '../components/MatchHeader'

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

  const handleRoundUpdate = useCallback((payload) => {
    const newRound = payload.new
    if (!newRound) return

    setRounds((prev) => {
      const exists = prev.find((r) => r.round_number === newRound.round_number)
      if (exists) {
        return prev.map((r) => r.round_number === newRound.round_number ? newRound : r)
      }
      return [...prev, newRound]
    })

    if (newRound.control_a != null) setControlA(newRound.control_a)
    if (newRound.control_b != null) setControlB(newRound.control_b)
    if (newRound.phase) setPhase(newRound.phase)
    if (newRound.evolution_deadline) setEvolutionDeadline(newRound.evolution_deadline)
    if (newRound.genome_diff_a) setDiffA(newRound.genome_diff_a)
    if (newRound.genome_diff_b) setDiffB(newRound.genome_diff_b)
    if (newRound.events) {
      setEvents((prev) => [...prev, ...newRound.events])
    }
  }, [])

  useEffect(() => {
    const fetchMatch = async () => {
      const { data } = await supabase
        .from('matches')
        .select('*')
        .eq('id', matchId)
        .single()
      if (data) setMatch(data)
    }

    const fetchRounds = async () => {
      const { data } = await supabase
        .from('rounds')
        .select('*')
        .eq('match_id', matchId)
        .order('round_number', { ascending: true })
      if (data) {
        setRounds(data)
        const latest = data[data.length - 1]
        if (latest) {
          if (latest.control_a != null) setControlA(latest.control_a)
          if (latest.control_b != null) setControlB(latest.control_b)
          if (latest.phase) setPhase(latest.phase)
          if (latest.evolution_deadline) setEvolutionDeadline(latest.evolution_deadline)
          if (latest.genome_diff_a) setDiffA(latest.genome_diff_a)
          if (latest.genome_diff_b) setDiffB(latest.genome_diff_b)
          if (latest.events) setEvents(latest.events)
        }
      }
    }

    fetchMatch()
    fetchRounds()

    const channel = supabase.channel(`match:${matchId}`)
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'rounds',
        filter: `match_id=eq.${matchId}`,
      }, handleRoundUpdate)
      .subscribe()

    return () => {
      supabase.removeChannel(channel)
    }
  }, [matchId, handleRoundUpdate])

  const agentA = match ? { name: match.agent_a_name, elo: match.agent_a_elo } : null
  const agentB = match ? { name: match.agent_b_name, elo: match.agent_b_elo } : null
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
        terrain={match?.terrain}
        roundCount={rounds.length}
        totalRounds={match?.total_rounds || 0}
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
