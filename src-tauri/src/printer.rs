#[cfg(windows)]
mod win_print {
  use std::ffi::OsString;
  use std::os::windows::ffi::OsStringExt;
  use std::ptr;
  use windows_sys::Win32::Graphics::Printing::{
    ClosePrinter, EndDocPrinter, EndPagePrinter, EnumPrintersW, OpenPrinterW, StartDocPrinterW,
    StartPagePrinter, WritePrinter, DOC_INFO_1W, PRINTER_ENUM_CONNECTIONS, PRINTER_ENUM_LOCAL,
    PRINTER_HANDLE, PRINTER_INFO_1W,
  };

  fn to_wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(std::iter::once(0)).collect()
  }

  unsafe fn wide_ptr_to_string(ptr_w: *const u16) -> String {
    if ptr_w.is_null() {
      return String::new();
    }
    let mut len = 0usize;
    while unsafe { *ptr_w.add(len) } != 0 {
      len += 1;
    }
    let slice = unsafe { std::slice::from_raw_parts(ptr_w, len) };
    OsString::from_wide(slice).to_string_lossy().into_owned()
  }

  pub fn list_printers() -> Result<Vec<String>, String> {
    let flags = PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS;
    let mut needed: u32 = 0;
    let mut returned: u32 = 0;

    unsafe {
      EnumPrintersW(
        flags,
        ptr::null(),
        1,
        ptr::null_mut(),
        0,
        &mut needed,
        &mut returned,
      );
    }

    if needed == 0 {
      return Ok(Vec::new());
    }

    let mut buffer = vec![0u8; needed as usize];
    let ok = unsafe {
      EnumPrintersW(
        flags,
        ptr::null(),
        1,
        buffer.as_mut_ptr(),
        needed,
        &mut needed,
        &mut returned,
      )
    };

    if ok == 0 {
      return Err(format!(
        "Gagal mengambil daftar printer Windows (kode {}).",
        std::io::Error::last_os_error()
      ));
    }

    let infos = unsafe {
      std::slice::from_raw_parts(buffer.as_ptr() as *const PRINTER_INFO_1W, returned as usize)
    };

    let mut names: Vec<String> = infos
      .iter()
      .map(|info| unsafe { wide_ptr_to_string(info.pName) })
      .filter(|name| !name.trim().is_empty())
      .collect();

    names.sort_by_key(|a| a.to_lowercase());
    names.dedup();
    Ok(names)
  }

  pub fn print_raw(printer_name: &str, bytes: &[u8]) -> Result<(), String> {
    let trimmed = printer_name.trim();
    if trimmed.is_empty() {
      return Err("Nama printer belum dipilih di Pengaturan Printer.".to_string());
    }
    if bytes.is_empty() {
      return Err("Data cetak struk kosong.".to_string());
    }

    let mut wide_printer = to_wide(trimmed);
    let mut handle = PRINTER_HANDLE {
      Value: ptr::null_mut(),
    };

    let opened = unsafe { OpenPrinterW(wide_printer.as_mut_ptr(), &mut handle, ptr::null()) };
    if opened == 0 || handle.Value.is_null() {
      return Err(format!(
        "Gagal membuka printer \"{}\" ({}).",
        trimmed,
        std::io::Error::last_os_error()
      ));
    }

    let mut doc_name = to_wide("Pouchy POS Struk");
    let mut datatype = to_wide("RAW");
    let doc_info = DOC_INFO_1W {
      pDocName: doc_name.as_mut_ptr(),
      pOutputFile: ptr::null_mut(),
      pDatatype: datatype.as_mut_ptr(),
    };

    let job_id = unsafe { StartDocPrinterW(handle, 1, &doc_info) };
    if job_id == 0 {
      let err = std::io::Error::last_os_error();
      unsafe { ClosePrinter(handle) };
      return Err(format!("Gagal memulai dokumen cetak RAW ({}).", err));
    }

    let page_started = unsafe { StartPagePrinter(handle) };
    if page_started == 0 {
      let err = std::io::Error::last_os_error();
      unsafe {
        EndDocPrinter(handle);
        ClosePrinter(handle);
      }
      return Err(format!("Gagal memulai halaman cetak ({}).", err));
    }

    let mut written: u32 = 0;
    let write_ok = unsafe {
      WritePrinter(
        handle,
        bytes.as_ptr() as *const _,
        bytes.len() as u32,
        &mut written,
      )
    };
    let write_err = std::io::Error::last_os_error();

    unsafe {
      EndPagePrinter(handle);
      EndDocPrinter(handle);
      ClosePrinter(handle);
    }

    if write_ok == 0 {
      return Err(format!("Gagal menulis data ke printer ({}).", write_err));
    }

    if (written as usize) < bytes.len() {
      return Err(format!(
        "Data cetak tidak terkirim penuh ({} dari {} byte).",
        written,
        bytes.len()
      ));
    }

    Ok(())
  }
}

#[tauri::command]
pub fn list_windows_printers() -> Result<Vec<String>, String> {
  #[cfg(windows)]
  {
    win_print::list_printers()
  }
  #[cfg(not(windows))]
  {
    Err("Cetak RAW hanya didukung di Windows.".to_string())
  }
}

#[tauri::command]
pub fn print_raw_bytes(printer_name: String, bytes: Vec<u8>) -> Result<(), String> {
  #[cfg(windows)]
  {
    win_print::print_raw(&printer_name, &bytes)
  }
  #[cfg(not(windows))]
  {
    let _ = (printer_name, bytes);
    Err("Cetak RAW hanya didukung di Windows.".to_string())
  }
}

