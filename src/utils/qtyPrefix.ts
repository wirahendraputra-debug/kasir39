export function parseOnlyQtyCommand(raw: string): number | null {
  const trimmed = raw.trim()
  const match = trimmed.match(
    /^(?:\+(\d+(?:[.,]\d+)?)|(\d+(?:[.,]\d+)?)\s*[*xX]|\*(\d+(?:[.,]\d+)?))$/
  )
  if (!match) return null
  const numStr = (match[1] ?? match[2] ?? match[3] ?? '').replace(',', '.')
  const num = Number(numStr)
  return !Number.isNaN(num) && num > 0 ? num : null
}

export function parseQtyAndKeyword(raw: string): { qty: number | null; keyword: string } {
  const trimmed = raw.trim()
  const match = trimmed.match(/^(?:\+(\d+(?:[.,]\d+)?)\s+|(\d+(?:[.,]\d+)?)\s*[*xX]\s*)(.+)$/)
  if (!match) {
    return { qty: null, keyword: trimmed }
  }
  const numStr = (match[1] ?? match[2] ?? '').replace(',', '.')
  const num = Number(numStr)
  const keyword = (match[3] ?? '').trim()
  if (!Number.isNaN(num) && num > 0 && keyword) {
    return { qty: num, keyword }
  }
  return { qty: null, keyword: trimmed }
}

