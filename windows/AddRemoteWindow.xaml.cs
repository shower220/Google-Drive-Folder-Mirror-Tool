using System.Windows;

namespace GoogleDriveFolderMirrorTool;

public partial class AddRemoteWindow : Window
{
    public string RemoteName { get; private set; } = "gdrive";
    public bool ReadOnlyScope { get; private set; } = true;

    public AddRemoteWindow()
    {
        InitializeComponent();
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
