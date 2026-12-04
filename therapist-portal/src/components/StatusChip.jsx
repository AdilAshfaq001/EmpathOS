import { Chip } from './ui'
import { STATUS_LABEL, STATUS_TONE } from '../lib/appointments'

export default function StatusChip({ status }) {
  return <Chip tone={STATUS_TONE[status]}>{STATUS_LABEL[status] || status}</Chip>
}
