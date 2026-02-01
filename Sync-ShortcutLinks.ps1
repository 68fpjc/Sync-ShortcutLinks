<#
.SYNOPSIS
    フォルダ構造をショートカットでミラーリングする同期スクリプト

.DESCRIPTION
    指定されたソースフォルダ内のすべてのファイルとフォルダ構造を
    デスティネーションフォルダにショートカット（.lnk）として同期します。

    - ソースのフォルダ階層をデスティネーションに再現
    - 各ファイルに対応するショートカットを作成
    - ソースに存在しないショートカットとフォルダを自動削除
    - 角括弧などの特殊文字を含むファイル名にも対応

.PARAMETER Source
    ミラーリング元のフォルダパス（監視元）

.PARAMETER Destination
    ショートカットを作成する先のフォルダパス（出力先）

.EXAMPLE
    .\Sync-ShortcutLinks.ps1 -Source "X:\share" -Destination "C:\Users\username\Documents\shortcuts\x\share"

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\path\to\Sync-ShortcutLinks.ps1" -Source "X:\share" -Destination "C:\Users\username\Documents\shortcuts\x\share"

.NOTES
    Author: 68fpjc
    Date: 2026-02-01
    Version: 1.0
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Source,

    [Parameter(Mandatory = $true)]
    [string]$Destination
)

# ==============================
# ShellLink (IShellLink) 定義
# ==============================
if (-not ([System.Management.Automation.PSTypeName]'ShellLinkNative.ShortcutHelper').Type) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace ShellLinkNative
{
    [ComImport]
    [Guid("00021401-0000-0000-C000-000000000046")]
    [ClassInterface(ClassInterfaceType.None)]
    public class ShellLink
    {
    }

    [ComImport]
    [Guid("000214F9-0000-0000-C000-000000000046")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellLinkW
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszName, int cch);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszDir, int cch);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszArgs, int cch);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
        void Resolve(IntPtr hwnd, uint fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [ComImport]
    [Guid("0000010B-0000-0000-C000-000000000046")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPersistFile
    {
        void GetClassID(out Guid pClassID);
        [PreserveSig] int IsDirty();
        void Load([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, uint dwMode);
        void Save([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, bool fRemember);
        void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string pszFileName);
        void GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string ppszFileName);
    }

    public static class ShellLinkFactory
    {
        public static IShellLinkW Create()
        {
            return (IShellLinkW)new ShellLink();
        }
    }

    public static class ShortcutHelper
    {
        public static void Create(string shortcutPath, string targetPath)
        {
            IShellLinkW link = (IShellLinkW)new ShellLink();
            link.SetPath(targetPath);
            IPersistFile persist = (IPersistFile)link;
            persist.Save(shortcutPath, true);
        }
    }
}
'@
}

# ==============================
# パラメータ検証
# ==============================
if (-not (Test-Path $Source)) {
    Write-Error "監視元フォルダが存在しません: $Source"
    exit 1
}

# Source/Destination をフルパスに正規化（区切りを \ に統一）
$Source = [System.IO.Path]::GetFullPath($Source)
$Destination = [System.IO.Path]::GetFullPath($Destination)

# Destination の親フォルダが存在するか確認
$destParent = Split-Path $Destination -Parent
if ($destParent -and -not (Test-Path $destParent)) {
    Write-Error "出力先の親フォルダが存在しません: $destParent"
    exit 1
}

# ==============================
# 同期処理
# ==============================
Write-Host "同期を開始します..."
Write-Host "  監視元: $Source"
Write-Host "  出力先: $Destination"

# フォルダ階層の作成
Write-Host "フォルダ構造をコピー中..."
$folderCount = 0
Get-ChildItem -Path $Source -Directory -Recurse | ForEach-Object {
    $newDir = $_.FullName.Replace($Source, $Destination)
    if (-not (Test-Path -LiteralPath $newDir)) {
        New-Item -ItemType Directory -Path $newDir -Force | Out-Null
        $folderCount++
    }
}
Write-Host "  作成されたフォルダ: $folderCount 個"

# ファイル → ショートカット作成
Write-Host "ショートカットを作成中..."
$fileCount = 0
$skippedCount = 0
Get-ChildItem -Path $Source -File -Recurse | ForEach-Object {
    $targetPath = $_.FullName
    $destPath = $targetPath.Replace($Source, $Destination)
    $shortcutPath = $destPath + ".lnk"

    # 既に存在する場合はスキップ
    if (Test-Path -LiteralPath $shortcutPath) {
        $skippedCount++
        return
    }

    $dir = Split-Path $shortcutPath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    [ShellLinkNative.ShortcutHelper]::Create($shortcutPath, $targetPath)
    $fileCount++
}
Write-Host "  作成されたショートカット: $fileCount 個"
Write-Host "  スキップされたショートカット: $skippedCount 個"

# ==============================
# 不要なショートカットとフォルダの削除
# ==============================
Write-Host "不要なショートカットを削除中..."
$deletedShortcuts = 0
if (Test-Path $Destination) {
    Get-ChildItem -Path $Destination -File -Recurse -Filter "*.lnk" | ForEach-Object {
        $shortcutPath = $_.FullName
        # .lnk を除去して元のパスを取得
        $destPath = $shortcutPath -replace '\.lnk$', ''
        $sourcePath = $destPath.Replace($Destination, $Source)

        # Source に対応するファイルが存在しない場合、ショートカットを削除
        # -LiteralPath を使用して角括弧などの特殊文字を含むパスを正しく処理
        if (-not (Test-Path -LiteralPath $sourcePath)) {
            Remove-Item $shortcutPath -Force
            $deletedShortcuts++
        }
    }
}
Write-Host "  削除されたショートカット: $deletedShortcuts 個"

Write-Host "不要なフォルダを削除中..."
$deletedFolders = 0
if (Test-Path $Destination) {
    # 深い階層から順に削除するため、フルパスの長さでソート
    Get-ChildItem -Path $Destination -Directory -Recurse |
    Sort-Object { $_.FullName.Length } -Descending |
    ForEach-Object {
        $destDir = $_.FullName
        $sourceDir = $destDir.Replace($Destination, $Source)

        # Source に対応するフォルダが存在しない場合、削除
        # -LiteralPath を使用して角括弧などの特殊文字を含むパスを正しく処理
        if (-not (Test-Path -LiteralPath $sourceDir)) {
            Remove-Item $destDir -Force -Recurse
            $deletedFolders++
        }
    }
}
Write-Host "  削除されたフォルダ: $deletedFolders 個"

Write-Host "同期が完了しました。"
