import { render, screen } from '@testing-library/react'
import { onSnapshot } from 'firebase/firestore'
import { describe, expect, it } from 'vitest'
import { UpcomingSlots } from './Profile'

const at = (days, hour) => {
  const d = new Date()
  d.setDate(d.getDate() + days)
  d.setHours(hour, 0, 0, 0)
  return d
}

describe('Profile and availability: upcoming slots (M12)', () => {
  it('shows booked times without knowing who booked them', () => {
    onSnapshot.mockImplementationOnce((ref, next) => {
      next({
        docs: [
          { id: 'a', data: () => ({ start: at(1, 10), mode: 'online', booked: false }) },
          { id: 'b', data: () => ({ start: at(1, 11), mode: 'online', booked: true, appointmentId: 'x' }) },
          // written before slots stopped naming the client
          { id: 'c', data: () => ({ start: at(2, 10), mode: 'both', bookedBy: 'old-uid' }) },
        ],
      })
      return () => {}
    })
    render(<UpcomingSlots uid="t1" />)
    expect(screen.getByText('1 open slot in the next 4 weeks')).toBeInTheDocument()
    expect(screen.getAllByTitle('Booked')).toHaveLength(2)
    expect(screen.getByTitle('Video')).toBeInTheDocument()
  })
})
