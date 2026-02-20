import React from 'react'
import ReactDOM from 'react-dom/client'
import { BrowserRouter, Routes, Route } from 'react-router-dom'
import './index.css'
import SpectatorPage from './pages/SpectatorPage'
import LeaderboardPage from './pages/LeaderboardPage'

ReactDOM.createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <BrowserRouter>
      <Routes>
        <Route path="/spectate/:matchId" element={<SpectatorPage />} />
        <Route path="/leaderboard" element={<LeaderboardPage />} />
        <Route path="/" element={<LeaderboardPage />} />
      </Routes>
    </BrowserRouter>
  </React.StrictMode>,
)
