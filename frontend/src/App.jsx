import { useEffect, useState } from 'react'

export default function App() {
  const [hello, setHello] = useState('...')
  const [notes, setNotes] = useState([])
  const [content, setContent] = useState('')
  const [error, setError] = useState('')

  async function loadNotes() {
    const res = await fetch('/api/notes')
    if (!res.ok) throw new Error(`GET /api/notes: ${res.status}`)
    setNotes(await res.json())
  }

  useEffect(() => {
    fetch('/api/hello')
      .then((r) => r.json())
      .then((d) => setHello(d.message))
      .catch(() => setHello('Không gọi được backend'))
    loadNotes().catch((e) => setError(e.message))
  }, [])

  async function addNote(e) {
    e.preventDefault()
    setError('')
    const res = await fetch('/api/notes', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ content }),
    })
    if (!res.ok) {
      setError(`Lưu thất bại (${res.status})`)
      return
    }
    setContent('')
    await loadNotes()
  }

  return (
    <main>
      <h1>devops-sample-app</h1>
      <p className="muted">Backend nói: {hello}</p>

      <form onSubmit={addNote}>
        <input
          value={content}
          onChange={(e) => setContent(e.target.value)}
          placeholder="Ghi chú mới"
          maxLength={500}
        />
        <button type="submit" disabled={!content.trim()}>Thêm</button>
      </form>
      {error && <p className="error">{error}</p>}

      <ul>
        {notes.map((n) => (
          <li key={n.id}>
            {n.content}
            <span className="muted"> · {new Date(n.createdAt).toLocaleString('vi-VN')}</span>
          </li>
        ))}
      </ul>
    </main>
  )
}
