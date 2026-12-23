using System.Windows;

namespace GoogleDriveFolderMirrorTool;

public partial class AddRemoteWindow : Window
{
    public string RemoteName { get; private set; } = "gdrive";
    public bool ReadOnlyScope { get; private set; } = true;

    public AddRemoteWindow(bool hasSharedOAuthClient = false)
    {
        InitializeComponent();
        if (hasSharedOAuthClient)
        {
            SharedCredsHintText.Text = "✅ 將自動套用你在「進階傳輸參數」儲存的共用 Client ID。";
            SharedCredsHintText.Foreground = new System.Windows.Media.SolidColorBrush(
                System.Windows.Media.Color.FromRgb(22, 163, 74));
        }
        RemoteNameTextBox.Focus();
        RemoteNameTextBox.SelectAll();
    }

    private void ConfirmButton_Click(object sender, RoutedEventArgs e)
    {
        var name = RemoteNameTextBox.Text.Trim();
        if (!RcloneService.IsValidRemoteName(name))
        {
            ErrorTextBlock.Text = "連線名稱格式不正確，請只使用英文字母、數字、底線 (_) 或連字號 (-)。";
            return;
        }

        RemoteName = name;
        ReadOnlyScope = ReadOnlyCheckBox.IsChecked == true;
        DialogResult = true;
        Close();
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }
}
