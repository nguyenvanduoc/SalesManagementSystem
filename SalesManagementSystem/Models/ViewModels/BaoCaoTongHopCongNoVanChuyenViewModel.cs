namespace SalesManagementSystem.Models.ViewModels
{
    /// <summary>
    /// Một dòng của Bảng tổng hợp công nợ vận tải (mỗi dòng = 1 đơn vị vận tải / phương tiện).
    /// Nợ = tiền vận chuyển phải trả (phiếu nhập Đã ghi), Có = đã thanh toán (phiếu chi vận chuyển).
    /// </summary>
    public class BaoCaoTongHopCongNoVanChuyenViewModel
    {
        public int IDPhuongTien { get; set; }
        public string TenPhuongTien { get; set; }
        public decimal SoDuDauKy { get; set; }
        public decimal PhatSinhNo { get; set; }
        public decimal PhatSinhCo { get; set; }
        public decimal SoDuCuoiKy => SoDuDauKy + PhatSinhNo - PhatSinhCo;
    }
}
