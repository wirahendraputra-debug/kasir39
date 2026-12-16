import type { PrinterSettings } from './printerSettings'

export interface ReceiptItemInput {
  name: string
  qty: number
  unit?: string
  price: number
  subtotal: number
  discountAmount?: number
  note?: string
}

export interface ReceiptPayload {
  storeName: string
  storeAddress?: string
  storePhone?: string
  number: string
  createdAt: string | Date
  paymentMethodName?: string
  paymentReference?: string
  items: ReceiptItemInput[]
  total: number
  paid: number
  change: number
  isReprint?: boolean
}

function sanitizeAscii(text: string): string {
  return text
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^\x20-\x7E]/g, ' ')
}

function formatNumberId(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    maximumFractionDigits: 0,
  }).format(Math.round(value))
}

function formatQtyId(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    minimumFractionDigits: 0,
    maximumFractionDigits: 2,
  }).format(value)
}

function formatDateTime(input: string | Date): string {
  const dt = input instanceof Date ? input : new Date(input)
  if (Number.isNaN(dt.getTime())) return String(input)
  return new Intl.DateTimeFormat('id-ID', {
    timeZone: 'Asia/Makassar',
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(dt)
}

function centerLine(text: string, width: number): string {
  const clean = sanitizeAscii(text).trim()
  if (clean.length >= width) return clean.slice(0, width)
  const padLeft = Math.floor((width - clean.length) / 2)
  return ' '.repeat(padLeft) + clean
}

function wrapText(text: string, width: number): string[] {
  const clean = sanitizeAscii(text).trim().replace(/\s+/g, ' ')
  if (!clean) return ['']
  const words = clean.split(' ')
  const lines: string[] = []
  let current = ''

  for (const word of words) {
    if (word.length > width) {
      if (current) {
        lines.push(current)
        current = ''
      }
      for (let i = 0; i < word.length; i += width) {
        lines.push(word.slice(i, i + width))
      }
      continue
    }
    const next = current ? `${current} ${word}` : word
    if (next.length <= width) {
      current = next
    } else {
      lines.push(current)
      current = word
    }
  }
  if (current) lines.push(current)
  return lines
}

function formatColumns(left: string, right: string, width: number): string {
  const l = sanitizeAscii(left)
  const r = sanitizeAscii(right)
  const minGap = 1
  if (l.length + minGap + r.length <= width) {
    return l + ' '.repeat(width - l.length - r.length) + r
  }
  const maxLeft = Math.max(1, width - minGap - r.length)
  return l.slice(0, maxLeft) + ' '.repeat(Math.max(1, width - maxLeft - r.length)) + r
}

export function formatReceiptText(
  receipt: ReceiptPayload,
  charsPerLine: number,
  marginChars = 0
): string {
  const totalCols = Math.max(16, Math.min(120, Math.round(charsPerLine)))
  const margin = Math.max(0, Math.min(6, Math.round(marginChars)))
  const width = Math.max(12, totalCols - margin * 2)
  const marginPad = margin > 0 ? ' '.repeat(margin) : ''
  const divider = '-'.repeat(width)
  const lines: string[] = []

  // Header toko
  for (const l of wrapText(receipt.storeName || 'Kasir Warung', width)) {
    lines.push(centerLine(l, width))
  }
  if (receipt.storeAddress?.trim()) {
    for (const l of wrapText(receipt.storeAddress, width)) {
      lines.push(centerLine(l, width))
    }
  }
  if (receipt.storePhone?.trim()) {
    lines.push(centerLine(`Telp: ${receipt.storePhone.trim()}`, width))
  }
  if (receipt.isReprint) {
    lines.push(centerLine('** CETAK ULANG **', width))
  }

  lines.push(divider)
  lines.push(formatColumns('No', receipt.number, width))
  lines.push(formatColumns('Tgl', formatDateTime(receipt.createdAt), width))
  if (receipt.paymentMethodName) {
    lines.push(formatColumns('Bayar', receipt.paymentMethodName, width))
  }
  if (receipt.paymentReference?.trim()) {
    lines.push(formatColumns('Ref', receipt.paymentReference.trim(), width))
  }
  lines.push(divider)

  // Daftar item: nama barang panjang turun ke baris berikutnya, angka rata kanan
  for (const item of receipt.items) {
    const nameLines = wrapText(item.name, width)
    for (const nl of nameLines) {
      lines.push(nl)
    }
    const unitPart = item.unit ? ` ${item.unit}` : ''
    const qtyPrice = `  ${formatQtyId(item.qty)}${unitPart} x ${formatNumberId(item.price)}`
    const subStr = formatNumberId(item.subtotal)
    lines.push(formatColumns(qtyPrice, subStr, width))
    if (item.discountAmount && item.discountAmount > 0) {
      lines.push(formatColumns('  Diskon', `-${formatNumberId(item.discountAmount)}`, width))
    }
    if (item.note?.trim()) {
      for (const noteLine of wrapText(`  Cat: ${item.note.trim()}`, width)) {
        lines.push(noteLine)
      }
    }
  }

  lines.push(divider)
  lines.push(formatColumns('TOTAL', `Rp ${formatNumberId(receipt.total)}`, width))
  lines.push(formatColumns('BAYAR', `Rp ${formatNumberId(receipt.paid)}`, width))
  lines.push(formatColumns('KEMBALI', `Rp ${formatNumberId(receipt.change)}`, width))
  lines.push(divider)
  lines.push(centerLine('Terima kasih telah berbelanja', width))

  const paddedLines = marginPad ? lines.map((l) => `${marginPad}${l}${marginPad}`) : lines
  return paddedLines.join('\r\n') + '\r\n'
}

export function buildRawReceiptBytes(
  receipt: ReceiptPayload,
  settings: PrinterSettings
): number[] {
  const text = formatReceiptText(receipt, settings.charsPerLine, settings.marginChars)
  const blankCount = Math.max(0, Math.min(20, Math.round(settings.trailingBlankLines)))
  const trailing = '\r\n'.repeat(blankCount)

  const bytes: number[] = []
  // ESC @ (Reset / Initialize printer — berlaku di ESC/POS & ESC/P)
  bytes.push(0x1b, 0x40)

  const body = text + trailing
  for (let i = 0; i < body.length; i++) {
    bytes.push(body.charCodeAt(i) & 0x7f)
  }

  if (settings.printerType === 'escpos' && settings.autoCut) {
    // GS V 66 0 (Feed & Partial Cut)
    bytes.push(0x1d, 0x56, 0x42, 0x00)
  }

  return bytes
}

