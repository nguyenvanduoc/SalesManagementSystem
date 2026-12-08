-- ==============================================================================
-- Script : KiemTra_TraHang_ChuaTruCongNo.sql
-- Mục đích: Kiểm tra các phiếu TRẢ HÀNG BÁN của khách chưa được trừ vào công nợ.
-- Lưu ý  : Script CHỈ ĐỌC (chỉ SELECT), không sửa dữ liệu. Chạy được nhiều lần,
--          trước hoặc sau khi chạy TraHangBan_TruCongNoKhachHang.sql.
--
-- Số tiền trừ công nợ của 1 phiếu trả hàng (= "Cần phải hoàn khách" trên phiếu):
--     Cộng tiền hàng trả (theo chi tiết) + Phí bốc xếp + Phí vận chuyển
-- Chỉ phiếu Đã ghi (TrangThai = 2) mới phải trừ công nợ.
--
-- Muốn XỬ LÝ (trừ công nợ cho phiếu còn sót) thì chạy:
--     EXEC sp_BAN_TraHangBan_CapNhatCongNo;
-- ==============================================================================
USE [SalesWarehouseDB]
GO

-- ------------------------------------------------------------------------------
-- PHẦN 1: SP công nợ nào trên DB thật có / không tính trả hàng
-- ------------------------------------------------------------------------------
SELECT
    p.name AS TenSP,
    CASE WHEN OBJECT_DEFINITION(p.object_id) LIKE '%BAN_TraHangBan%'
         THEN N'Có trừ trả hàng'
         ELSE N'KHÔNG trừ trả hàng' END AS KetQua,
    p.modify_date AS NgaySuaCuoi
FROM sys.procedures p
WHERE p.name IN (
    'sp_CongNoKhachHang_GetList',
    'sp_CongNoKhachHang_GetDetail',
    'sp_CongNoKhachHang_ExportSP02',
    'sp_BaoCao_DoiChieuCongNoKhachHang',
    'sp_BAN_TraHangBan_CapNhatCongNo'
)
ORDER BY p.name;
GO

-- ------------------------------------------------------------------------------
-- PHẦN 2: Danh sách phiếu trả hàng ĐÃ GHI chưa trừ (hoặc trừ sai) công nợ
-- ------------------------------------------------------------------------------
IF COL_LENGTH('BAN_TraHangBan', 'SoTienTruCongNo') IS NULL
BEGIN
    PRINT N'Chưa chạy SQL_Scripts/TraHangBan_TruCongNoKhachHang.sql';
    PRINT N'=> TẤT CẢ phiếu trả hàng Đã ghi dưới đây đều CHƯA trừ công nợ.';

    SELECT
        th.SoChungTu                              AS SoPhieuTra,
        CONVERT(VARCHAR(10), th.NgayChungTu, 103) AS NgayTra,
        dh.SoDonHang,
        kh.TenKhachHang,
        ISNULL(ct.TongThanhTien, 0)               AS TienHangTra,
        ISNULL(th.PhiBocXep, 0)                   AS PhiBocXep,
        ISNULL(th.PhiVanChuyen, 0)                AS PhiVanChuyen,
        ISNULL(ct.TongThanhTien, 0) + ISNULL(th.PhiBocXep, 0) + ISNULL(th.PhiVanChuyen, 0) AS SoTienPhaiTruCongNo,
        CASE WHEN ISNULL(th.TongTienHang, 0) <> ISNULL(ct.TongThanhTien, 0)
             THEN N'Lệch tổng tiền đầu phiếu và chi tiết' ELSE N'' END AS CanhBao
    FROM BAN_TraHangBan th
    OUTER APPLY (SELECT SUM(ISNULL(c.ThanhTien, 0)) AS TongThanhTien
                 FROM BAN_TraHangBanChiTiet c WHERE c.IDTraHang = th.ID) ct
    LEFT JOIN NS_KhachHang  kh ON kh.ID = th.IDKhachHang
    LEFT JOIN NS_DonDatHang dh ON dh.ID = th.IDDonDatHang
    WHERE th.TrangThai = 2
    ORDER BY th.NgayChungTu DESC, th.SoChungTu DESC;
END
ELSE
BEGIN
    -- Chế độ xem: chỉ liệt kê phiếu cần trừ / chỉnh công nợ, không sửa dữ liệu
    EXEC sp_BAN_TraHangBan_CapNhatCongNo @ChiXem = 1;
END
GO
