import { useState } from 'react'
import { render, screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { onSnapshot } from 'firebase/firestore'
import { describe, expect, it } from 'vitest'
import WeekHours from '../../components/WeekHours'
import { DAYS } from '../../lib/hours'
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
          { id: 'a', data: () => ({ start: at(1, 10), booked: false }) },
          { id: 'b', data: () => ({ start: at(1, 11), booked: true, appointmentId: 'x' }) },
          { id: 'c', data: () => ({ start: at(2, 10), booked: true }) },
        ],
      })
      return () => {}
    })
    render(<UpcomingSlots uid="t1" />)
    expect(screen.getByText('1 open slot in the next 4 weeks')).toBeInTheDocument()
    expect(screen.getAllByTitle('Booked or held for a client')).toHaveLength(2)
    expect(screen.getByTitle('Open')).toBeInTheDocument()
  })
})

describe('weekly hours', () => {
  let saved
  function Week({ start }) {
    const [weekly, setWeekly] = useState({ ...Object.fromEntries(DAYS.map(([d]) => [d, []])), ...start })
    saved = weekly
    return <WeekHours weekly={weekly} onChange={setWeekly} session={50} buffer={10} />
  }
  const day = (name) => within(screen.getByRole('group', { name }))

  it('sets a time with the hour and minute buttons and the AM/PM switch', async () => {
    render(<Week start={{ tue: [{ start: '09:00', end: '12:00' }] }} />)
    expect(day('Tuesday').getByText('3 sessions')).toBeInTheDocument()
    const start = within(day('Tuesday').getByRole('group', { name: 'Tuesday start' }))
    await userEvent.click(start.getByRole('button', { name: 'PM' }))
    // 9 PM to 12 PM would be a 15-hour night: most likely AM and PM mixed up
    expect(day('Tuesday').getByRole('status')).toHaveTextContent('hours that run past midnight must end before noon. Check AM and PM.')
    const end = within(day('Tuesday').getByRole('group', { name: 'Tuesday end' }))
    await userEvent.click(end.getByRole('button', { name: /Tuesday end: 12:00\. Change the time/ }))
    const pop = within(screen.getByRole('dialog', { name: 'Tuesday end time' }))
    await userEvent.click(pop.getByRole('button', { name: '11' }))
    await userEvent.click(pop.getByRole('button', { name: ':30' }))
    expect(screen.queryByRole('dialog', { name: 'Tuesday end time' })).not.toBeInTheDocument()
    await userEvent.click(end.getByRole('button', { name: 'PM' }))
    expect(saved.tue).toEqual([{ start: '21:00', end: '23:30' }])
    expect(day('Tuesday').getByText('2 sessions')).toBeInTheDocument()
  })

  it('takes hours that run past midnight, and keeps the next day clear of them', async () => {
    render(<Week start={{ fri: [{ start: '22:30', end: '02:00' }], sat: [{ start: '01:00', end: '04:00' }] }} />)
    expect(day('Friday').queryByRole('status')).not.toBeInTheDocument()
    expect(day('Friday').getByText('next day')).toBeInTheDocument()
    expect(day('Friday').getByText('3 sessions')).toBeInTheDocument() // 10:30, 11:30 and 12:30
    expect(day('Saturday').getByRole('status')).toHaveTextContent("Friday's hours run until 2:00 AM, so these can't start before then.")
    const start = within(day('Saturday').getByRole('group', { name: 'Saturday start' }))
    await userEvent.click(start.getByRole('button', { name: /Saturday start: 1:00\. Change the time/ }))
    await userEvent.click(within(screen.getByRole('dialog', { name: 'Saturday start time' })).getByRole('button', { name: '2' }))
    await userEvent.click(within(screen.getByRole('dialog', { name: 'Saturday start time' })).getByRole('button', { name: ':00' }))
    expect(saved.sat).toEqual([{ start: '02:00', end: '04:00' }])
    expect(day('Saturday').queryByRole('status')).not.toBeInTheDocument()
  })

  it('moves a time by 5 minutes with the arrow keys and closes the panel with Escape', async () => {
    render(<Week start={{ fri: [{ start: '09:00', end: '12:00' }] }} />)
    const field = day('Friday').getByRole('button', { name: /Friday start: 9:00/ })
    field.focus()
    await userEvent.keyboard('{ArrowUp}{ArrowUp}')
    expect(saved.fri[0].start).toBe('09:10')
    await userEvent.click(day('Friday').getByRole('button', { name: /Friday start: 9:10/ }))
    expect(screen.getByRole('dialog', { name: 'Friday start time' })).toBeInTheDocument()
    await userEvent.keyboard('{Escape}')
    expect(screen.queryByRole('dialog', { name: 'Friday start time' })).not.toBeInTheDocument()
  })

  it('copies any day to any other days', async () => {
    const hours = [{ start: '16:00', end: '20:00' }]
    render(<Week start={{ mon: [{ start: '09:00', end: '12:00' }], thu: hours }} />)
    await userEvent.click(screen.getByRole('button', { name: "Copy Monday's hours" }))
    const box = within(screen.getByRole('dialog'))
    expect(box.getByRole('button', { name: 'Copy' })).toBeDisabled()
    await userEvent.selectOptions(box.getByLabelText(/Copy from/), 'Thursday')
    expect(box.getByText('4:00 PM to 8:00 PM')).toBeInTheDocument()
    await userEvent.click(box.getByRole('button', { name: 'Weekend' }))
    await userEvent.click(box.getByRole('button', { name: 'Monday' }))
    await userEvent.click(box.getByRole('button', { name: 'Copy to 3 days' }))
    expect([saved.mon, saved.sat, saved.sun, saved.tue]).toEqual([hours, hours, hours, []])
  })

  it('switches a day off and back on with the same hours', async () => {
    const hours = [{ start: '10:00', end: '13:00' }]
    render(<Week start={{ wed: hours }} />)
    const sw = screen.getByRole('switch', { name: 'Available on Wednesday' })
    await userEvent.click(sw)
    expect(saved.wed).toEqual([])
    await userEvent.click(sw)
    expect(saved.wed).toEqual(hours)
  })
})
