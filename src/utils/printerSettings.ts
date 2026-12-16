export type PrinterType = 'escpos' | 'escp'
export type PaperWidthMm = 58 | 76 | 80

export interface PrinterSettings {
  printerName: string
  printerType: PrinterType
  paperWidth: PaperWidthMm
  charsPerLine: number
  marginChars: number
  trailingBlankLines: number
  autoCut: boolean
}

const STORAGE_KEY = 'kasir_printer_settings_v1'

export function defaultCharsForWidth(width: PaperWidthMm): number {
  if (width === 58) return 32
  if (width === 76) return 40
  return 48
}

export const DEFAULT_PRINTER_SETTINGS: PrinterSettings = {
  printerName: '',
  printerType: 'escpos',
  paperWidth: 58,
  charsPerLine: 32,
  marginChars: 1,
  trailingBlankLines: 3,
  autoCut: true,
}

export function loadPrinterSettings(): PrinterSettings {
  if (typeof window === 'undefined') return { ...DEFAULT_PRINTER_SETTINGS }
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY)
    if (!raw) return { ...DEFAULT_PRINTER_SETTINGS }
    const parsed = JSON.parse(raw) as Partial<PrinterSettings>
    const paperWidth: PaperWidthMm =
      parsed.paperWidth === 76 || parsed.paperWidth === 80 ? parsed.paperWidth : 58
    const printerType: PrinterType = parsed.printerType === 'escp' ? 'escp' : 'escpos'
    const charsNum = Number(parsed.charsPerLine)
    const marginNum = Number(parsed.marginChars)
    const blankNum = Number(parsed.trailingBlankLines)

    return {
      printerName: typeof parsed.printerName === 'string' ? parsed.printerName : '',
      printerType,
      paperWidth,
      charsPerLine:
        Number.isFinite(charsNum) && charsNum >= 16 && charsNum <= 120
          ? Math.round(charsNum)
          : defaultCharsForWidth(paperWidth),
      marginChars:
        Number.isFinite(marginNum) && marginNum >= 0 && marginNum <= 6
          ? Math.round(marginNum)
          : 1,
      trailingBlankLines:
        Number.isFinite(blankNum) && blankNum >= 0 && blankNum <= 20
          ? Math.round(blankNum)
          : 3,
      autoCut: typeof parsed.autoCut === 'boolean' ? parsed.autoCut : true,
    }
  } catch {
    return { ...DEFAULT_PRINTER_SETTINGS }
  }
}

export function savePrinterSettings(settings: PrinterSettings): void {
  if (typeof window === 'undefined') return
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(settings))
}

