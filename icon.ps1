# Padlock icon drawn in code, shared by the tray, the window and the desktop shortcut.
Add-Type -AssemblyName System.Drawing

function New-LockBitmap([int]$size) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.ScaleTransform($size / 64.0, $size / 64.0)
    $green = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(31, 169, 113))
    $white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 6)
    $g.FillEllipse($green, 1, 1, 62, 62)
    $g.DrawArc($pen, 22, 12, 20, 22, 180, 180)    # shackle
    $g.DrawLine($pen, 22, 23, 22, 32)
    $g.DrawLine($pen, 42, 23, 42, 32)
    $g.FillRectangle($white, 16, 30, 32, 23)      # body
    $g.FillEllipse($green, 28, 35, 8, 8)          # keyhole
    $g.FillRectangle($green, 30, 40, 4, 8)
    $g.Dispose()
    $bmp
}

# Writes a multi-size .ico (PNG entries).
function Save-LockIcon([string]$path) {
    $sizes = 16, 24, 32, 48, 64, 256
    $images = foreach ($s in $sizes) {
        $ms = New-Object IO.MemoryStream
        $b = New-LockBitmap $s
        $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $b.Dispose()
        , $ms.ToArray()
    }
    $out = New-Object IO.BinaryWriter([IO.File]::Create($path))
    $out.Write([uint16]0); $out.Write([uint16]1); $out.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $dim = [byte]($sizes[$i] % 256)
        $out.Write($dim); $out.Write($dim); $out.Write([byte]0); $out.Write([byte]0)
        $out.Write([uint16]1); $out.Write([uint16]32)
        $out.Write([uint32]$images[$i].Length); $out.Write([uint32]$offset)
        $offset += $images[$i].Length
    }
    foreach ($img in $images) { $out.Write([byte[]]$img) }
    $out.Close()
}
