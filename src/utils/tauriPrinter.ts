import { invoke } from '@tauri-apps/api/core'
import { loadPrinterSettings } from './printerSettings'
import { buildRawReceiptBytesWithLogo, type ReceiptPayload } from './receiptFormatter'

export function isTauriRuntime(): boolean {
  if (typeof window === 'undefined') return false
  return __IS_TAURI__ || '__TAURI_INTERNALS__' in window
}

export async function listWindowsPrinters(): Promise<string[]> {
  if (!isTauriRuntime()) return []
  return await invoke<string[]>('list_windows_printers')
}

export async function printRawBytes(printerName: string, bytes: number[]): Promise<void> {
  if (!isTauriRuntime()) {
    throw new Error('Cetak silent hanya tersedia di aplikasi desktop Tauri.')
  }
  await invoke('print_raw_bytes', {
    printerName,
    bytes,
  })
}

export async function printReceiptSilent(receipt: ReceiptPayload): Promise<void> {
  const settings = loadPrinterSettings()
  if (!settings.printerName.trim()) {
    throw new Error('Printer belum dipilih. Atur di menu Pengaturan Printer.')
  }
  const bytes = await buildRawReceiptBytesWithLogo(receipt, settings)
  await printRawBytes(settings.printerName, bytes)
}

