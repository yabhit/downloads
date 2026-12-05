# downloads

Binary releases for software published by [yabhit](https://github.com/yabhit).

Source code is not here. This repository holds compiled artifacts only.

## Products

| Product | Version | Platform | Download |
|---|---|---|---|
| FileGrid | 1.2.2 | Windows x64 | [zip](../../releases/download/filegrid-v1.2.2/filegrid-v1.2.2-windows-amd64.zip) |

Chrome extensions are distributed through the Chrome Web Store and do not appear here.

## Naming

- Tag: `<product>-v<version>` — e.g. `filegrid-v1.2.2`
- Asset: `<product>-v<version>-<platform>.zip` — e.g. `filegrid-v1.2.2-windows-amd64.zip`

Each product gets its own tag namespace inside this single repository, so one release never overwrites another.

Do not link `releases/latest` anywhere: it points at whichever product was published most recently, not at a specific product.

## Direct asset URL

```
https://github.com/yabhit/downloads/releases/download/<tag>/<asset>
```

## Publishing

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -Product filegrid -Version 1.2.2 -Path "E:\CodexElse\FileGrid\dist\filegrid-v1.2.2-windows-amd64.zip"
```

The `-ExecutionPolicy Bypass` flag is required: the default Windows policy refuses to run `.ps1` files.

The script creates the tag, the GitHub Release, uploads the asset, and prints the direct URL to paste into the product page.

Re-publishing a version that already exists requires `-Force`, which deletes the old release and tag first.

After publishing, update the product page entry (version + download URL) in `yabhit.github.io`.

## Verification

```powershell
Get-FileHash .\filegrid-v1.2.2-windows-amd64.zip -Algorithm SHA256
```

Compare against the hash listed in the release notes.
