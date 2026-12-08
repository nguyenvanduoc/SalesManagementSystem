namespace SalesManagementSystem.Helpers
{
    /// <summary>
    /// Lưu trữ các mã biểu mẫu được dùng chung toàn hệ thống để tránh hardcode string.
    /// </summary>
    public static class BieuMauConstants
    {
        // Nhóm Nhân Sự
        public const string QUYET_DINH_NHAN_SU = "QD_NHANSU";
        public const string HOP_DONG_LAO_DONG = "HD_LAODONG";
        public const string PHIEU_LUONG = "PL_NHANSU";
        public const string DS_NHAN_SU = "NS01";
        public const string DS_NHAN_SU_THEO_CHUC_VU = "NS02";
        public const string DS_CHI_TIET_DON_HANG = "DH01";

        // Thêm các mã biểu mẫu khác ở đây (Ví dụ nhóm Hàng Hoá, Kho, ...)
        public const string DS_SO_QUY = "SQ01";
        public const string CNKH = "CNKH";
        public const string CNKH_SP02 = "CNKH02";
        public const string DCKH01 = "DCKH01";

        // Báo cáo đối chiếu nhập NCC: Bảng tổng hợp công nợ phải trả theo từng nhà cung cấp
        public const string TH_CONG_NO_PHAI_TRA_NCC = "THCNPT";

        // Báo cáo công nợ vận tải: Bảng tổng hợp công nợ phải trả theo từng đơn vị vận tải
        public const string TH_CONG_NO_VAN_TAI = "THCNVT";
    }
}
