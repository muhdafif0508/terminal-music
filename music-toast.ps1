# Shows a quiet Windows toast for the song that just started.
# Called by music.lua; not meant to be run by hand.
param([string]$Title)

$null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

$text = [System.Security.SecurityElement]::Escape($Title)
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml(@"
<toast duration="short">
  <visual><binding template="ToastGeneric">
    <text>Now playing</text>
    <text>$text</text>
  </binding></visual>
  <audio silent="true"/>
</toast>
"@)

$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
$toast.Tag = 'now-playing'
$toast.Group = 'music'
$toast.ExpirationTime = [DateTimeOffset]::Now.AddSeconds(15)

# Shown under Windows PowerShell's name, so no app registration is needed.
$appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
