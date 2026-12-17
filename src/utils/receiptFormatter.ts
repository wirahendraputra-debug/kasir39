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
  storeLogoUrl?: string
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

  const payLabel = receipt.paymentMethodName?.trim()
    ? `BAYAR (${receipt.paymentMethodName.trim()})`
    : 'BAYAR'

  lines.push(divider)
  lines.push(formatColumns('TOTAL', `Rp ${formatNumberId(receipt.total)}`, width))
  lines.push(formatColumns(payLabel, `Rp ${formatNumberId(receipt.paid)}`, width))
  lines.push(formatColumns('KEMBALI', `Rp ${formatNumberId(receipt.change)}`, width))
  lines.push(divider)
  lines.push(centerLine('Terima kasih telah berbelanja', width))

  const paddedLines = marginPad ? lines.map((l) => `${marginPad}${l}${marginPad}`) : lines
  return paddedLines.join('\r\n') + '\r\n'
}

function appendAsciiText(bytes: number[], text: string) {
  for (let i = 0; i < text.length; i++) {
    bytes.push(text.charCodeAt(i) & 0x7f)
  }
}

function buildTextSectionBytes(
  receipt: ReceiptPayload,
  settings: PrinterSettings
): number[] {
  const text = formatReceiptText(receipt, settings.charsPerLine, settings.marginChars)
  const blankCount = Math.max(0, Math.min(20, Math.round(settings.trailingBlankLines)))
  const trailing = '\r\n'.repeat(blankCount)
  const bytes: number[] = []

  if (settings.printerType !== 'escpos') {
    appendAsciiText(bytes, text + trailing)
    return bytes
  }

  const totalCols = Math.max(16, Math.min(120, Math.round(settings.charsPerLine)))
  const margin = Math.max(0, Math.min(6, Math.round(settings.marginChars)))
  const width = Math.max(12, totalCols - margin * 2)
  const rawLines = text.split('\r\n')

  for (const line of rawLines) {
    const trimmed = line.trim()
    const isTotalLine = trimmed.startsWith('TOTAL ')
    if (isTotalLine) {
      // Bold ON (ESC E 1) + ukuran lebih besar: 2x lebar+tinggi jika muat, atau 2x tinggi
      const useDoubleBoth = trimmed.length <= Math.floor(width / 2)
      bytes.push(0x1b, 0x45, 0x01)
      bytes.push(0x1d, 0x21, useDoubleBoth ? 0x11 : 0x01)
      appendAsciiText(bytes, (useDoubleBoth ? trimmed : line) + '\r\n')
      // Reset ukuran & bold normal
      bytes.push(0x1d, 0x21, 0x00)
      bytes.push(0x1b, 0x45, 0x00)
    } else {
      appendAsciiText(bytes, line + '\r\n')
    }
  }

  appendAsciiText(bytes, trailing)
  return bytes
}

/**
 * Mengonversi gambar logo outlet menjadi byte raster ESC/POS (GS v 0),
 * disesuaikan dengan lebar kertas (58mm vs 80mm).
 */
async function buildEscPosLogoBytes(logoUrl: string, charsPerLine: number): Promise<number[]> {
  if (typeof document === 'undefined' || !logoUrl.trim()) return []
  const maxWidthPx = charsPerLine <= 34 ? 192 : 280
  const maxHeightPx = charsPerLine <= 34 ? 88 : 112

  const img = await new Promise<HTMLImageElement | null>((resolve) => {
    const el = new Image()
    el.crossOrigin = 'anonymous'
    const timer = setTimeout(() => resolve(null), 1500)
    el.onload = () => {
      clearTimeout(timer)
      resolve(el)
    }
    el.onerror = () => {
      clearTimeout(timer)
      resolve(null)
    }
    el.src = logoUrl
  })

  if (!img || !img.naturalWidth || !img.naturalHeight) return []

  const scale = Math.min(maxWidthPx / img.naturalWidth, maxHeightPx / img.naturalHeight, 1)
  const w = Math.max(8, Math.round(img.naturalWidth * scale))
  const h = Math.max(8, Math.round(img.naturalHeight * scale))
  const alignedW = Math.ceil(w / 8) * 8

  const canvas = document.createElement('canvas')
  canvas.width = alignedW
  canvas.height = h
  const ctx = canvas.getContext('2d')
  if (!ctx) return []

  // Latar putih untuk gambar transparan (PNG)
  ctx.fillStyle = '#ffffff'
  ctx.fillRect(0, 0, alignedW, h)
  const offsetX = Math.floor((alignedW - w) / 2)
  ctx.drawImage(img, offsetX, 0, w, h)

  const imgData = ctx.getImageData(0, 0, alignedW, h).data
  const bytesPerRow = alignedW / 8
  const raster: number[] = []

  // Center align (ESC a 1)
  raster.push(0x1b, 0x61, 0x01)
  // GS v 0 m xL xH yL yH
  raster.push(
    0x1d,
    0x76,
    0x30,
    0x00,
    bytesPerRow & 0xff,
    (bytesPerRow >> 8) & 0xff,
    h & 0xff,
    (h >> 8) & 0xff
  )

  for (let y = 0; y < h; y++) {
    for (let bx = 0; bx < bytesPerRow; bx++) {
      let byte = 0
      for (let bit = 0; bit < 8; bit++) {
        const x = bx * 8 + bit
        const idx = (y * alignedW + x) * 4
        const r = imgData[idx]
        const g = imgData[idx + 1]
        const b = imgData[idx + 2]
        const lum = 0.299 * r + 0.587 * g + 0.114 * b
        if (lum < 150) {
          byte |= 1 << (7 - bit)
        }
      }
      raster.push(byte)
    }
  }

  // Kembali ke left align (ESC a 0) + 1 baris spasi
  raster.push(0x1b, 0x61, 0x00, 0x0a)
  return raster
}

export function buildRawReceiptBytes(
  receipt: ReceiptPayload,
  settings: PrinterSettings
): number[] {
  const bytes: number[] = []
  // ESC @ (Reset / Initialize printer — berlaku di ESC/POS & ESC/P)
  bytes.push(0x1b, 0x40)
  bytes.push(...buildTextSectionBytes(receipt, settings))

  if (settings.printerType === 'escpos' && settings.autoCut) {
    // GS V 66 0 (Feed & Partial Cut)
    bytes.push(0x1d, 0x56, 0x42, 0x00)
  }

  return bytes
}

export async function buildRawReceiptBytesWithLogo(
  receipt: ReceiptPayload,
  settings: PrinterSettings
): Promise<number[]> {
  const bytes: number[] = []
  bytes.push(0x1b, 0x40)

  if (settings.printerType === 'escpos' && receipt.storeLogoUrl?.trim()) {
    try {
      const logoBytes = await buildEscPosLogoBytes(receipt.storeLogoUrl, settings.charsPerLine)
      if (logoBytes.length > 0) {
        bytes.push(...logoBytes)
      }
    } catch {
      // Lanjutkan cetak teks tanpa logo jika gagal memproses gambar
    }
  }

  bytes.push(...buildTextSectionBytes(receipt, settings))

  if (settings.printerType === 'escpos' && settings.autoCut) {
    bytes.push(0x1d, 0x56, 0x42, 0x00)
  }

  return bytes
}

