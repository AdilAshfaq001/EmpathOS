import { useCallback, useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import Cropper from 'react-easy-crop'
import Icon from './Icon'
import { Alert, Avatar, Button, Modal } from './ui'
import { rupees } from '../lib/appointments'
import { colorFor, initials } from '../lib/format'
import { drawCrop, fileProblem, loadPicture, photoBlob, usePhoto, PHOTO_MIN } from '../lib/photo'

const ZOOM_MIN = 1
const ZOOM_MAX = 4

/**
 * What the profile will show: the new photo being chosen, none (removed), or
 * the saved one. [draft] is null (no change), { blob, url } or 'remove'.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function usePhotoShown(therapist, draft) {
  const saved = usePhoto(therapist.id, therapist.photoVersion)
  if (draft === 'remove') return null
  return draft?.url || saved
}

/**
 * The photo in the Edit profile window: change or remove it. Nothing is saved
 * here: the change waits, like the other fields, until Save profile (Discard
 * drops it). [onDraft] gets { blob, url } for a new photo, 'remove', or null.
 */
export default function PhotoField({ therapist, profile, draft, onDraft, size = 96 }) {
  const shown = usePhotoShown(therapist, draft)
  // Whether there is a photo (it may still be downloading), not whether it has loaded.
  const has = draft === 'remove' ? false : !!(draft?.url || therapist.photoVersion)
  const name = therapist.profile?.fullName || ''
  const [editing, setEditing] = useState(false)
  const changed = draft != null
  return (
    <div className="phf">
      <button
        type="button"
        className="pha-btn"
        aria-label={has ? 'Change your photo' : 'Add a photo'}
        onClick={() => setEditing(true)}
      >
        <Avatar name={name} size={size} src={shown} />
        <span className="pha-cam" aria-hidden="true"><Icon name="camera" size={15} /></span>
        <span className="pha-hov" aria-hidden="true">{has ? 'Change' : 'Add photo'}</span>
      </button>
      <div className="phf-side">
        <strong>Profile photo</strong>
        <small>
          {changed
            ? draft === 'remove'
              ? 'Your photo will be removed when you save. Clients will see your initials.'
              : 'Your new photo is saved with the rest when you press Save profile.'
            : has
              ? 'Clients see it in Find a therapist, on your profile, on their sessions and in the call.'
              : 'Optional. A clear photo of your face helps clients feel at ease before the first session.'}
        </small>
        <div className="phf-acts">
          <Button type="button" variant="sec" size="sm" icon="upload" onClick={() => setEditing(true)}>
            {has ? 'Change photo' : 'Add photo'}
          </Button>
          {has && (
            <Button type="button" variant="ghost" size="sm" className="dang" icon="trash" onClick={() => onDraft(therapist.photoVersion ? 'remove' : null)}>
              Remove photo
            </Button>
          )}
          {changed && (
            <Button type="button" variant="ghost" size="sm" onClick={() => onDraft(null)}>
              {draft === 'remove' ? 'Keep my photo' : 'Undo'}
            </Button>
          )}
        </div>
      </div>
      {editing && createPortal(
        <PhotoDialog
          therapist={therapist}
          profile={profile}
          onClose={() => setEditing(false)}
          onPicked={(blob) => {
            onDraft({ blob, url: URL.createObjectURL(blob) })
            setEditing(false)
          }}
        />,
        document.body, // over the Edit profile window, not inside it
      )}
    </div>
  )
}

/** Choose a picture, frame it in the circle, see how clients will see it, save. */
export function PhotoDialog({ therapist, profile, onClose, onPicked }) {
  const [src, setSrc] = useState(null) // the picture as a canvas
  const [srcUrl, setSrcUrl] = useState(null)
  const [crop, setCrop] = useState({ x: 0, y: 0 })
  const [zoom, setZoom] = useState(1)
  const [deg, setDeg] = useState(0)
  const [area, setArea] = useState(null)
  const [preview, setPreview] = useState(null)
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const [over, setOver] = useState(false)
  const input = useRef(null)
  const frame = useRef(0)

  async function take(file) {
    setError(null)
    const problem = fileProblem(file)
    if (problem) return setError(problem)
    try {
      const canvas = await loadPicture(file)
      setSrc(canvas)
      setSrcUrl(canvas.toDataURL('image/jpeg', 0.92))
      setCrop({ x: 0, y: 0 })
      setZoom(1)
      setDeg(0)
    } catch (err) {
      setError(err.message)
    }
    return undefined
  }

  // The previews follow the frame as it moves (once a frame, not on every event).
  const onArea = useCallback(
    (_, pixels) => {
      setArea(pixels)
      cancelAnimationFrame(frame.current)
      frame.current = requestAnimationFrame(() => {
        if (src) setPreview(drawCrop(src, pixels, deg, 240).toDataURL('image/jpeg', 0.85))
      })
    },
    [src, deg],
  )
  useEffect(() => () => cancelAnimationFrame(frame.current), [])

  const tooSmall = area && area.width < PHOTO_MIN

  async function use() {
    setBusy(true)
    setError(null)
    try {
      onPicked(await photoBlob(src, area, deg))
    } catch (err) {
      setError(err.message)
      setBusy(false)
    }
  }

  const zoomBy = (d) => setZoom((z) => Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, Math.round((z + d) * 10) / 10)))

  return (
    <Modal title="Profile photo" onClose={() => !busy && onClose()} wide>
      {!src ? (
        <>
          <div
            className={`phd-drop${over ? ' over' : ''}`}
            onDragOver={(e) => {
              e.preventDefault()
              setOver(true)
            }}
            onDragLeave={() => setOver(false)}
            onDrop={(e) => {
              e.preventDefault()
              setOver(false)
              take(e.dataTransfer.files?.[0])
            }}
          >
            <span className="phd-ico" aria-hidden="true"><Icon name="camera" size={26} /></span>
            <strong>Drag a photo here</strong>
            <span>or</span>
            <Button variant="sec" icon="upload" onClick={() => input.current?.click()}>Choose a photo</Button>
            <input
              ref={input}
              type="file"
              accept="image/jpeg,image/png,image/webp"
              hidden
              aria-label="Choose a photo"
              onChange={(e) => {
                take(e.target.files?.[0])
                e.target.value = ''
              }}
            />
          </div>
          <ul className="phd-tips">
            <li><Icon name="check" size={15} />A recent photo of your face, looking at the camera</li>
            <li><Icon name="check" size={15} />Good light and a plain background</li>
            <li><Icon name="check" size={15} />Just you: no group photos, logos or text</li>
          </ul>
          <small className="hint">JPG or PNG. Clients see it in Find a therapist, on your profile, on their sessions and in the call.</small>
          {error && <Alert tone="error">{error}</Alert>}
        </>
      ) : (
        <>
          <div className="phd-grid">
            <div className="phd-edit">
              <div className="phd-crop">
                <Cropper
                  image={srcUrl}
                  crop={crop}
                  zoom={zoom}
                  rotation={deg}
                  minZoom={ZOOM_MIN}
                  maxZoom={ZOOM_MAX}
                  aspect={1}
                  cropShape="round"
                  showGrid={false}
                  onCropChange={setCrop}
                  onZoomChange={setZoom}
                  onCropAreaChange={onArea}
                  onCropComplete={onArea}
                />
              </div>
              <p className="phd-help">Drag to move. Use the slider or scroll to zoom.</p>
              <div className="phd-tools">
                <button type="button" className="ib" onClick={() => zoomBy(-0.2)} aria-label="Zoom out" disabled={zoom <= ZOOM_MIN}>
                  <Icon name="minus" size={18} />
                </button>
                <input
                  type="range"
                  min={ZOOM_MIN}
                  max={ZOOM_MAX}
                  step={0.05}
                  value={zoom}
                  onChange={(e) => setZoom(Number(e.target.value))}
                  aria-label="Zoom"
                />
                <button type="button" className="ib" onClick={() => zoomBy(0.2)} aria-label="Zoom in" disabled={zoom >= ZOOM_MAX}>
                  <Icon name="plus" size={18} />
                </button>
                <button type="button" className="ib" onClick={() => setDeg((d) => (d + 90) % 360)} aria-label="Turn a quarter" title="Turn a quarter">
                  <Icon name="rotate" size={18} />
                </button>
              </div>
            </div>
            <PhotoPreviews therapist={therapist} profile={profile} url={preview} />
          </div>
          {tooSmall && <Alert tone="warn">Zoomed in too far: the photo would look blurry. Zoom out a little.</Alert>}
          {error && <Alert tone="error">{error}</Alert>}
          <div className="rowb phd-foot">
            <Button variant="ghost" onClick={() => { setSrc(null); setSrcUrl(null); setPreview(null); setError(null) }} disabled={busy}>
              Choose another
            </Button>
            <span className="grow" />
            <Button variant="ghost" onClick={onClose} disabled={busy}>Cancel</Button>
            <Button busy={busy} disabled={!area || tooSmall} onClick={use}>Use this photo</Button>
          </div>
        </>
      )}
    </Modal>
  )
}

/** How clients will see the photo: the app's Find a therapist card, the profile and a session. */
export function PhotoPreviews({ therapist, profile, url }) {
  const name = therapist.profile?.fullName || ''
  const stars = therapist.reviews?.average
  const specialties = profile?.specialties?.length ? profile.specialties : therapist.profile?.specialties || []
  const fee = Number(profile?.sessionFee ?? therapist.profile?.sessionFee) || null
  const ini = initials(name)
  return (
    <div className="phd-prev" aria-label="How clients will see your photo">
      <span className="phd-lbl">Find a therapist</span>
      <div className="phd-card">
        <div className="phd-tile" style={{ background: colorFor(name) }}>
          {url ? <img src={url} alt="" /> : <b>{ini}</b>}
          <span className="phd-star">{stars != null ? <><Icon name="star" size={11} />{Number(stars).toFixed(1)}</> : 'New'}</span>
        </div>
        <strong>{name}</strong>
        <small>{specialties.slice(0, 2).join(' · ') || 'Your specialties'}</small>
        {fee && <em>{rupees(fee)}</em>}
      </div>
      <div className="phd-rounds">
        <div>
          <span className="phd-lbl">Your profile</span>
          <span className="phd-round" style={{ width: 76, height: 76, background: colorFor(name) }}>{url ? <img src={url} alt="" /> : ini}</span>
        </div>
        <div>
          <span className="phd-lbl">Sessions</span>
          <span className="phd-round" style={{ width: 44, height: 44, background: colorFor(name) }}>{url ? <img src={url} alt="" /> : ini}</span>
        </div>
      </div>
    </div>
  )
}
