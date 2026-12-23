using System.Collections.ObjectModel;
using System.Windows;
using System.Windows.Input;

namespace GoogleDriveFolderMirrorTool;

public partial class HistoryWindow : Window
{
    private readonly ObservableCollection<MirrorHistoryItem> _items;
    private readonly Action<MirrorHistoryItem> _onDelete;
    private readonly Action _onClearAll;

    public MirrorHistoryItem? SelectedItemToApply { get; private set; }

    public HistoryWindow(
        IEnumerable<MirrorHistoryItem> items,
        Action<MirrorHistoryItem> onDelete,
        Action onClearAll)
    {
        InitializeComponent();
        _items = new ObservableCollection<MirrorHistoryItem>(items);
        _onDelete = onDelete;
        _onClearAll = onClearAll;

        HistoryListBox.ItemsSource = _items;
        UpdateEmptyState();
    }

    private void UpdateEmptyState()
    {
        EmptyHintText.Visibility = _items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ApplyButton_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is MirrorHistoryItem item)
        {
            SelectedItemToApply = item;
            DialogResult = true;
            Close();
        }
    }

    private void DeleteButton_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is MirrorHistoryItem item)
        {
            _items.Remove(item);
            _onDelete(item);
            UpdateEmptyState();
        }
    }

    private void ClearAllButton_Click(object sender, RoutedEventArgs e)
    {
        if (_items.Count == 0) return;
        var result = System.Windows.MessageBox.Show(
            this,
            "確定要清空所有本機下載歷史紀錄嗎？",
            "確認清空",
            MessageBoxButton.YesNo,
            MessageBoxImage.Question
        );
        if (result == MessageBoxResult.Yes)
        {
            _items.Clear();
            _onClearAll();
            UpdateEmptyState();
        }
    }

    private void HistoryListBox_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (HistoryListBox.SelectedItem is MirrorHistoryItem item)
        {
            SelectedItemToApply = item;
            DialogResult = true;
            Close();
        }
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }
}
