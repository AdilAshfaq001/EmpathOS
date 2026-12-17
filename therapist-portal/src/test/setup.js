// Vitest setup: DOM matchers, and the Firebase SDK replaced by inert fakes so
// no unit test ever reaches the real project. Tests that need data mock the
// API layer (src/lib/api.js) or override these fakes.
import '@testing-library/jest-dom/vitest'
import { cleanup } from '@testing-library/react'
import { afterEach, vi } from 'vitest'
import { clearCached } from '../lib/useCached'

vi.mock('firebase/app', () => ({ initializeApp: vi.fn(() => ({})) }))
vi.mock('firebase/auth', () => ({
  getAuth: vi.fn(() => ({ currentUser: null })),
  onIdTokenChanged: vi.fn(() => () => {}),
  signOut: vi.fn(async () => {}),
}))
vi.mock('firebase/firestore', () => ({
  getFirestore: vi.fn(() => ({})),
  collection: vi.fn((...path) => ({ path })),
  doc: vi.fn((...path) => ({ path })),
  query: vi.fn((q) => q),
  where: vi.fn(() => ({})),
  orderBy: vi.fn(() => ({})),
  limit: vi.fn(() => ({})),
  onSnapshot: vi.fn((ref, next) => {
    next({ docs: [], exists: () => false })
    return () => {}
  }),
  getDoc: vi.fn(async () => ({ exists: () => false, data: () => undefined })),
  addDoc: vi.fn(async () => ({ id: 'new-template' })),
  setDoc: vi.fn(async () => {}),
  deleteDoc: vi.fn(async () => {}),
  updateDoc: vi.fn(async () => {}),
  writeBatch: vi.fn(() => ({ update: vi.fn(), commit: vi.fn(async () => {}) })),
  serverTimestamp: vi.fn(() => 'SERVER_TIMESTAMP'),
}))

// jsdom has no layout; ProseMirror asks for rectangles when it scrolls the selection.
const rect = { x: 0, y: 0, top: 0, left: 0, right: 0, bottom: 0, width: 0, height: 0, toJSON: () => ({}) }
const rects = Object.assign([], { item: () => null })
if (!Range.prototype.getClientRects) Range.prototype.getClientRects = () => rects
if (!Range.prototype.getBoundingClientRect) Range.prototype.getBoundingClientRect = () => rect
if (!Element.prototype.getClientRects) Element.prototype.getClientRects = () => rects
if (!document.elementFromPoint) document.elementFromPoint = () => null
if (!window.HTMLMediaElement.prototype.play || !window.HTMLMediaElement.prototype.play.__fake) {
  window.HTMLMediaElement.prototype.play = Object.assign(async () => {}, { __fake: true })
}

afterEach(() => {
  cleanup()
  localStorage.clear()
  clearCached()
})
