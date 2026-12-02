# Installers

The programs are **not stored in this repository**: Chrome (175 MB) and Zoom (221 MB) are over GitHub's 100 MB file limit, and installers go out of date.
`Setup-StudyLaptop.ps1` downloads the current versions from the official sources and refuses to install anything whose digital signature is not
valid **and** from the expected publisher.

| Program | Official source | Publisher checked |
|---|---|---|
| Google Chrome (enterprise MSI, 64-bit) | `https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi` | Google LLC |
| Zoom Workplace (MSI, 64-bit) | `https://zoom.us/client/latest/ZoomInstallerFull.msi?archType=x64` | Zoom |
| Notepad++ (x64 installer) | latest release of `notepad-plus-plus/notepad-plus-plus` on GitHub | Notepad++ |
| Python 3.13 (64-bit) | newest `3.13.x` on `https://www.python.org/ftp/python/` | Python Software Foundation |

## Optional: offline package

To rebuild with no internet for the installers, put the files here before copying the folder to the laptop (any version works; the signature is checked):

```
installers\chrome\googlechromestandaloneenterprise64.msi
installers\zoom\ZoomInstallerFull.msi
installers\notepadpp\npp.8.9.9.1.Installer.x64.exe
installers\python\python-3.13.17-amd64.exe
```

Versions used when this was built (Nov 2026), SHA-256 for reference:

- Chrome 158.0.8127.89 `AA958C31C82A744EBA52E1354BF2D97AE3B413D5ECD14125BDF7DB1B1F44C99B`
- Zoom 7.2.5.51704 `8E81E0D7DC401880C4CDFD14DB8BED51308608B7AA67FA1E2CA31CCAA71CAD93`
- Notepad++ 8.9.9.1 `CE3267F5C4E7E42F847E00F4B20234DA6150647203033CDDE34A69593EFC3152`
- Python 3.13.17 `5DA012101BA2E17113A9A1CD901E9CE1441086F2B7ECB5DE06EC94163899A190`

Python must be 3.13 (the scripts expect `C:\Program Files\Python313`), installed for all users. Microsoft 365 (64-bit) is **not** handled by the setup script: install it by hand first.
