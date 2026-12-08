export interface ParsedCsv {
  headers: string[]
  rows: string[][]
  delimiter: ',' | ';'
}

function detectDelimiter(firstLine: string): ',' | ';' {
  let commaCount = 0
  let semicolonCount = 0
  let inQuotes = false

  for (let i = 0; i < firstLine.length; i++) {
    const ch = firstLine[i]
    if (ch === '"') {
      inQuotes = !inQuotes
    } else if (!inQuotes) {
      if (ch === ',') commaCount++
      else if (ch === ';') semicolonCount++
    }
  }

  return semicolonCount > commaCount ? ';' : ','
}

function parseCsvLines(text: string, delimiter: ',' | ';'): string[][] {
  const rows: string[][] = []
  let currentRow: string[] = []
  let currentCell = ''
  let inQuotes = false

  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    const next = text[i + 1]

    if (inQuotes) {
      if (ch === '"' && next === '"') {
        currentCell += '"'
        i++
      } else if (ch === '"') {
        inQuotes = false
      } else {
        currentCell += ch
      }
      continue
    }

    if (ch === '"') {
      inQuotes = true
    } else if (ch === delimiter) {
      currentRow.push(currentCell.trim())
      currentCell = ''
    } else if (ch === '\r' && next === '\n') {
      currentRow.push(currentCell.trim())
      if (currentRow.some((cell) => cell !== '')) {
        rows.push(currentRow)
      }
      currentRow = []
      currentCell = ''
      i++
    } else if (ch === '\n' || ch === '\r') {
      currentRow.push(currentCell.trim())
      if (currentRow.some((cell) => cell !== '')) {
        rows.push(currentRow)
      }
      currentRow = []
      currentCell = ''
    } else {
      currentCell += ch
    }
  }

  if (currentCell !== '' || currentRow.length > 0) {
    currentRow.push(currentCell.trim())
    if (currentRow.some((cell) => cell !== '')) {
      rows.push(currentRow)
    }
  }

  return rows
}

export function parseCsvText(rawText: string): ParsedCsv {
  const cleanText = rawText.replace(/^\uFEFF/, '')
  const firstBreak = cleanText.search(/\r?\n/)
  const firstLine = firstBreak >= 0 ? cleanText.slice(0, firstBreak) : cleanText
  const delimiter = detectDelimiter(firstLine)
  const allRows = parseCsvLines(cleanText, delimiter)

  if (allRows.length === 0) {
    return { headers: [], rows: [], delimiter }
  }

  const [headers, ...rows] = allRows
  return { headers, rows, delimiter }
}

export function escapeCsvCell(value: string | number): string {
  const str = String(value ?? '')
  if (str.includes('"') || str.includes(',') || str.includes('\n') || str.includes(';')) {
    return `"${str.replace(/"/g, '""')}"`
  }
  return str
}

export function downloadCsvFile(filename: string, rows: Array<Array<string | number>>) {
  const content = rows.map((row) => row.map(escapeCsvCell).join(',')).join('\r\n')
  const blob = new Blob(['\uFEFF' + content], {
    type: 'text/csv;charset=utf-8;',
  })
  const url = URL.createObjectURL(blob)
  const link = document.createElement('a')
  link.href = url
  link.download = filename
  link.click()
  URL.revokeObjectURL(url)
}

