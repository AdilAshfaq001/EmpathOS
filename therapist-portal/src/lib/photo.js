import { useEffect, useState } from 'react'
import { doc, getDoc } from 'firebase/firestore'
import { db } from '../firebase'
import { api } from './api'

/** The backend's limits (api/app/routers/profile.py). */
export const PHOTO_SIZE = 512
export const PHOTO_MIN = 128
export const PHOTO_MAX_BYTES = 300 * 1024
/** What can be chosen: big phone photos are shrunk before anything else. */
export const PICK_MAX_BYTES = 20 * 1024 * 1024
const WORK_SIDE = 1600 // the picture is worked on at this size at most

// Object URLs by `${tid}@${version}`, so each version is fetched once per visit.
const cache = new Map()

/**
 * The therapist's photo as an image URL, or null (none, or not loaded yet).
 * [version] is the profile's photoVersion: a new version fetches the new picture.
 */
export function usePhoto(tid, version) {
  const key = tid && version ? `${tid}@${version}` : null
  const [, setLoaded] = useState(null) // re-renders once a download lands in the cache
  useEffect(() => {
    if (!key || cache.has(key)) return undefined
    let live = true
    getDoc(doc(db, 'therapists', tid, 'public', 'photo'))
      .then((snap) => {
        const d = snap.data()
        if (!d?.data) return
        cache.set(key, URL.createObjectURL(new Blob([d.data.toUint8Array()], { type: d.mime || 'image/jpeg' })))
        if (live) setLoaded(key)
      })
      .catch(() => {}) // the initials stay
    return () => {
      live = false
    }
  }, [key, tid])
  return key ? cache.get(key) || null : null
}

/** Shows a just-saved photo at once, without downloading it again. */
export function primePhoto(tid, version, blob) {
  cache.set(`${tid}@${version}`, URL.createObjectURL(blob))
}

/** Why a chosen file can't be used, or null. */
export function fileProblem(file) {
  if (!file) return 'Choose a picture.'
  if (!/^image\/(jpeg|png|webp)$/.test(file.type)) return 'Choose a JPG or PNG picture.'
  if (file.size > PICK_MAX_BYTES) return 'That picture is over 20 MB. Choose a smaller one.'
  return null
}

/**
 * Reads a chosen picture into a canvas of at most 1600 px, which is what the
 * editor shows and crops from. Too small to make a clear photo: an error.
 */
export async function loadPicture(file) {
  const url = URL.createObjectURL(file)
  try {
    const img = await new Promise((resolve, reject) => {
      const i = new Image()
      i.onload = () => resolve(i)
      i.onerror = () => reject(new Error("That file isn't a picture we can open. Choose a JPG or PNG."))
      i.src = url
    })
    const w = img.naturalWidth
    const h = img.naturalHeight
    if (Math.min(w, h) < PHOTO_MIN) throw new Error('That picture is too small. Choose one at least 128 pixels wide.')
    const scale = Math.min(1, WORK_SIDE / Math.max(w, h))
    const canvas = document.createElement('canvas')
    canvas.width = Math.round(w * scale)
    canvas.height = Math.round(h * scale)
    const ctx = canvas.getContext('2d')
    ctx.fillStyle = '#fff' // a transparent PNG gets a white ground, not black
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
    return canvas
  } finally {
    URL.revokeObjectURL(url)
  }
}

/** The size of a [w] x [h] picture turned by [deg] degrees. */
export function turnedSize(w, h, deg) {
  const r = (deg * Math.PI) / 180
  return {
    width: Math.round(Math.abs(Math.cos(r) * w) + Math.abs(Math.sin(r) * h)),
    height: Math.round(Math.abs(Math.sin(r) * w) + Math.abs(Math.cos(r) * h)),
  }
}

// The picture turned by a quarter, kept while the therapist only moves and zooms.
let turned = { src: null, deg: 0, canvas: null }
function turn(src, deg) {
  if (!deg) return src
  if (turned.src === src && turned.deg === deg) return turned.canvas
  const { width, height } = turnedSize(src.width, src.height, deg)
  const canvas = document.createElement('canvas')
  canvas.width = width
  canvas.height = height
  const ctx = canvas.getContext('2d')
  ctx.translate(width / 2, height / 2)
  ctx.rotate((deg * Math.PI) / 180)
  ctx.drawImage(src, -src.width / 2, -src.height / 2)
  turned = { src, deg, canvas }
  return canvas
}

/**
 * The square the therapist framed ([area] in pixels of the turned picture, as
 * the cropper reports it), drawn [size] pixels wide.
 */
export function drawCrop(src, area, deg, size) {
  const from = turn(src, deg)
  const out = document.createElement('canvas')
  out.width = size
  out.height = size
  const ctx = out.getContext('2d')
  ctx.imageSmoothingQuality = 'high'
  ctx.drawImage(from, area.x, area.y, area.width, area.height, 0, 0, size, size)
  return out
}

/**
 * The photo to upload: the framed square as a JPEG of at most 512 px. Drawing
 * it anew also drops what the file carried besides the picture (such as where
 * a phone photo was taken).
 */
export async function photoBlob(src, area, deg) {
  const canvas = drawCrop(src, area, deg, Math.min(PHOTO_SIZE, Math.round(area.width)))
  for (const q of [0.86, 0.75, 0.6]) {
    const blob = await new Promise((r) => canvas.toBlob(r, 'image/jpeg', q))
    if (blob && blob.size <= PHOTO_MAX_BYTES) return blob
  }
  throw new Error('That picture is too detailed to save. Try another one.')
}

export function uploadPhoto(blob) {
  const form = new FormData()
  form.append('file', blob, 'photo.jpg')
  return api('/therapists/me/photo', { method: 'POST', form })
}

export function removePhoto() {
  return api('/therapists/me/photo', { method: 'DELETE' })
}
