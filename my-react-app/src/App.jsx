import { useState } from 'react'
import './App.css'

const API_BASE_URL = (import.meta.env.VITE_API_BASE_URL || '').replace(/\/$/, '')

function Icon({ name, size = 20 }) {
  const icons = {
    lock: <><rect x="4" y="10" width="16" height="11" rx="3"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/><path d="M12 15v2"/></>,
    user: <><circle cx="12" cy="8" r="4"/><path d="M4.5 21a7.5 7.5 0 0 1 15 0"/></>,
    mail: <><rect x="3" y="5" width="18" height="14" rx="3"/><path d="m4 7 8 6 8-6"/></>,
    eye: <><path d="M2.5 12s3.5-6 9.5-6 9.5 6 9.5 6-3.5 6-9.5 6-9.5-6-9.5-6Z"/><circle cx="12" cy="12" r="2.5"/></>,
    eyeOff: <><path d="m3 3 18 18"/><path d="M10.6 6.2A10.8 10.8 0 0 1 12 6c6 0 9.5 6 9.5 6a15 15 0 0 1-2.1 2.8"/><path d="M6.2 6.2C3.8 8 2.5 12 2.5 12s3.5 6 9.5 6a9.7 9.7 0 0 0 3-.5"/><path d="M9.9 9.9a3 3 0 0 0 4.2 4.2"/></>,
    arrow: <><path d="M5 12h14"/><path d="m14 7 5 5-5 5"/></>,
    check: <><circle cx="12" cy="12" r="9"/><path d="m8 12 2.7 2.7L16.5 9"/></>,
  }

  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      {icons[name]}
    </svg>
  )
}

function App() {
  const [mode, setMode] = useState('login')
  const [showPassword, setShowPassword] = useState(false)
  const [loading, setLoading] = useState(false)
  const [notice, setNotice] = useState(null)
  const [form, setForm] = useState({ username: '', email: '', password: '', confirmPassword: '' })
  const [sessionUser, setSessionUser] = useState(() => {
    try { return JSON.parse(localStorage.getItem('cloudtronix_user')) } catch { return null }
  })

  const isSignup = mode === 'signup'

  function updateField(event) {
    setForm((current) => ({ ...current, [event.target.name]: event.target.value }))
  }

  function switchMode(nextMode) {
    setMode(nextMode)
    setNotice(null)
    setForm({ username: '', email: '', password: '', confirmPassword: '' })
  }

  async function submitForm(event) {
    event.preventDefault()
    setNotice(null)

    if (isSignup && form.password !== form.confirmPassword) {
      setNotice({ type: 'error', text: 'Passwords do not match.' })
      return
    }

    setLoading(true)
    try {
      const endpoint = isSignup ? '/api/signup/' : '/api/login/'
      const payload = isSignup
        ? { username: form.username.trim(), email: form.email.trim(), password: form.password }
        : { username: form.username.trim(), password: form.password }

      const response = await fetch(`${API_BASE_URL}${endpoint}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      })

      const data = await response.json().catch(() => ({}))
      if (!response.ok) {
        throw new Error(data.detail || 'Unable to complete your request.')
      }

      localStorage.setItem('cloudtronix_access', data.access)
      localStorage.setItem('cloudtronix_refresh', data.refresh)
      localStorage.setItem('cloudtronix_user', JSON.stringify(data.user))
      setSessionUser(data.user)
      setNotice({ type: 'success', text: data.detail || (isSignup ? 'Account created.' : 'Welcome back.') })
    } catch (error) {
      setNotice({ type: 'error', text: error.message || 'Could not connect to the server.' })
    } finally {
      setLoading(false)
    }
  }

  function logout() {
    localStorage.removeItem('cloudtronix_access')
    localStorage.removeItem('cloudtronix_refresh')
    localStorage.removeItem('cloudtronix_user')
    setSessionUser(null)
    setNotice(null)
  }

  if (sessionUser) {
    return (
      <main className="app-shell">
        <nav className="topbar">
          <div className="brand"><span className="brand-mark"><span /></span><span>Cloudtronix</span></div>
          <button className="logout-button" onClick={logout}>Sign out</button>
        </nav>
        <section className="success-state">
          <div className="success-icon"><Icon name="check" size={34} /></div>
          <p className="eyebrow">Secure workspace</p>
          <h1>Welcome, {sessionUser.username}</h1>
          <p>You are signed in and ready to continue.</p>
          <div className="account-card">
            <span>Account</span>
            <strong>{sessionUser.email}</strong>
          </div>
        </section>
      </main>
    )
  }

  return (
    <main className="auth-shell">
      <section className="brand-panel">
        <div className="brand"><span className="brand-mark"><span /></span><span>Cloudtronix</span></div>
        <div className="brand-content">
          <p className="eyebrow">Secure cloud access</p>
          <h1>One account.<br />Every workspace.</h1>
          <p>Manage your cloud operations from one calm, secure place.</p>
          <div className="feature-list">
            <div><span><Icon name="check" size={16} /></span> Enterprise-grade security</div>
            <div><span><Icon name="check" size={16} /></span> Fast, reliable access</div>
          </div>
        </div>
        <p className="brand-footer">© 2026 Cloudtronix</p>
      </section>

      <section className="form-panel">
        <div className="auth-card">
          <div className="mobile-brand"><span className="brand-mark"><span /></span><span>Cloudtronix</span></div>
          <div className="mode-tabs" role="tablist" aria-label="Authentication mode">
            <button className={mode === 'login' ? 'active' : ''} onClick={() => switchMode('login')} type="button">Sign in</button>
            <button className={mode === 'signup' ? 'active' : ''} onClick={() => switchMode('signup')} type="button">Create account</button>
          </div>

          <header>
            <p className="eyebrow">{isSignup ? 'Get started' : 'Welcome back'}</p>
            <h2>{isSignup ? 'Create your account' : 'Sign in to your account'}</h2>
            <p>{isSignup ? 'Enter your details to create a new workspace.' : 'Enter your credentials to access your workspace.'}</p>
          </header>

          {notice && (
            <div className={`notice ${notice.type}`} role="alert">
              {notice.text}
            </div>
          )}

          <form onSubmit={submitForm}>
            <label>
              <span>Username</span>
              <div className="input-wrap">
                <Icon name="user" />
                <input name="username" value={form.username} onChange={updateField} placeholder="Enter username" autoComplete="username" required />
              </div>
            </label>

            {isSignup && (
              <label>
                <span>Email address</span>
                <div className="input-wrap">
                  <Icon name="mail" />
                  <input name="email" type="email" value={form.email} onChange={updateField} placeholder="you@company.com" autoComplete="email" required />
                </div>
              </label>
            )}

            <label>
              <span>Password</span>
              <div className="input-wrap">
                <Icon name="lock" />
                <input name="password" type={showPassword ? 'text' : 'password'} value={form.password} onChange={updateField} placeholder="Enter password" autoComplete={isSignup ? 'new-password' : 'current-password'} required />
                <button className="password-toggle" type="button" onClick={() => setShowPassword((value) => !value)} aria-label={showPassword ? 'Hide password' : 'Show password'}>
                  <Icon name={showPassword ? 'eyeOff' : 'eye'} size={18} />
                </button>
              </div>
            </label>

            {isSignup && (
              <label>
                <span>Confirm password</span>
                <div className="input-wrap">
                  <Icon name="lock" />
                  <input name="confirmPassword" type={showPassword ? 'text' : 'password'} value={form.confirmPassword} onChange={updateField} placeholder="Confirm password" autoComplete="new-password" required />
                </div>
              </label>
            )}

            <button className="submit-button" type="submit" disabled={loading}>
              <span>{loading ? 'Please wait...' : isSignup ? 'Create account' : 'Sign in'}</span>
              {!loading && <Icon name="arrow" size={18} />}
            </button>
          </form>

          <p className="switch-copy">
            {isSignup ? 'Already have an account?' : 'New to Cloudtronix?'}
            <button type="button" onClick={() => switchMode(isSignup ? 'login' : 'signup')}>
              {isSignup ? 'Sign in' : 'Create account'}
            </button>
          </p>
        </div>
      </section>
    </main>
  )
}

export default App
