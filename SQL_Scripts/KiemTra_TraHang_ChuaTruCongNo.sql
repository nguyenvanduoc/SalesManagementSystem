-- ==============================================================================
-- Script : KiemTra_TraHang_ChuaTruCongNo.sql
-- Mục đích: Kiểm tra các phiếu TRẢ HÀNG BÁN của khách chưa được trừ vào công nợ.
-- Lưu ý  : Script CHỈ ĐỌC (chỉ SELECT), không sửa dữ liệu. Chạy được nhiều lần.
--
-- Bối cảnh:
--   - sp_BAN_TraHangBan_GhiSo khi ghi sổ chỉ nhập lại kho (KHO_GiaoDichKho),
--     KHÔNG giảm BAN_ChungTuBanHang.ConLai và KHÔNG tạo bút toán công nợ.
--   - Màn hình "Công nợ khách hàng" (sp_CongNoKhachHang_*) chỉ tính
--     Bán hàng - Phiếu thu, KHÔNG trừ trả hàng.
--   - Chỉ "Báo cáo đối chiếu KH" (sp_BaoCao_DoiChieuCongNoKhachHang) có trừ trả hàng.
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
    'sp_CongNoKhachHang_GetDashboard',
    'sp_CongNoKhachHang_GetDetail',
    'sp_CongNoKhachHang_ExportSP02',
    'sp_BaoCao_DoiChieuCongNoKhachHang',
    'sp_Dashboard_GetData',
    'sp_BAN_TraHangBan_GhiSo'
)
ORDER BY p.name;
GO

-- ------------------------------------------------------------------------------
-- PHẦN 2: Danh sách phiếu trả hàng ĐÃ GHI (TrangThai = 2) chưa trừ công nợ
--   ChuaTruCongNo = tiền trả hàng chưa được hoàn tiền / chưa cấn trừ vào nợ
-- ------------------------------------------------------------------------------
;WITH TienChiTiet AS (
    SELECT IDTraHang, SUM(ISNULL(ThanhTien, 0)) AS TongThanhTienChiTiet
    FROM BAN_TraHangBanChiTiet
    GROUP BY IDTraHang
),
ChungTuBan AS (
    -- Chứng từ bán hàng (đã ghi) của đơn hàng bị trả
    SELECT IDDonDatHang,
           MIN(SoChungTu)        AS SoChungTuBan,
           SUM(TongCong)         AS TongCongBan,
           SUM(DaThanhToan)      AS DaThanhToanBan,
           SUM(ConLai)           AS ConLaiBan
    FROM BAN_ChungTuBanHang
    WHERE IsDeleted = 0 AND TrangThai = 2 AND IDDonDatHang IS NOT NULL
    GROUP BY IDDonDatHang
)
SELECT
    th.SoChungTu                              AS SoPhieuTra,
    CONVERT(VARCHAR(10), th.NgayChungTu, 103) AS NgayTra,
    dh.SoDonHang,
    kh.TenKhachHang,
    th.TongSoLuong,
    th.TongTienHang                           AS TongTienTra,
    ISNULL(tc.TongThanhTienChiTiet, 0)        AS TongTienTraTheoChiTiet,
    ISNULL(th.TongTienDaHoan, 0)              AS DaHoan,
    ISNULL(th.TongTienHang, 0) - ISNULL(th.TongTienDaHoan, 0) AS ChuaTruCongNo,
    cb.SoChungTuBan,
    cb.TongCongBan,
    cb.DaThanhToanBan,
    cb.ConLaiBan                              AS ConLaiChungTuBan_ChuaTruTraHang,
    CASE
        WHEN ISNULL(th.TongTienHang, 0) <> ISNULL(tc.TongThanhTienChiTiet, 0)
            THEN N'Lệch tổng tiền đầu phiếu và chi tiết'
        WHEN cb.SoChungTuBan IS NULL
            THEN N'Đơn hàng chưa có chứng từ bán đã ghi'
        ELSE N''
    END                                       AS CanhBao
FROM BAN_TraHangBan th
LEFT JOIN TienChiTiet   tc ON tc.IDTraHang = th.ID
LEFT JOIN NS_KhachHang  kh ON kh.ID = th.IDKhachHang
LEFT JOIN NS_DonDatHang dh ON dh.ID = th.IDDonDatHang
LEFT JOIN ChungTuBan    cb ON cb.IDDonDatHang = th.IDDonDatHang
WHERE th.TrangThai = 2
  AND ISNULL(th.TongTienHang, 0) - ISNULL(th.TongTienDaHoan, 0) > 0
ORDER BY th.NgayChungTu DESC, th.SoChungTu DESC;
GO

-- ------------------------------------------------------------------------------
-- PHẦN 3: Ảnh hưởng theo từng khách hàng
--   CongNo_ManHinh  = Bán hàng - Phiếu thu      (đang hiện ở màn Công nợ KH)
--   CongNo_DungRa   = Bán hàng - Trả hàng - Phiếu thu
--   ChenhLech       = số tiền trả hàng chưa được trừ
-- ------------------------------------------------------------------------------
;WITH Ban AS (
    SELECT IDKhachHang, SUM(TongCong) AS TongBan
    FROM BAN_ChungTuBanHang
    WHERE IsDeleted = 0 AND TrangThai = 2
    GROUP BY IDKhachHang
),
Thu AS (
    SELECT IDKhachHang, SUM(SoTienThu) AS TongThu
    FROM KT_PhieuThu
    WHERE TrangThai = 2
    GROUP BY IDKhachHang
),
Tra AS (
    SELECT IDKhachHang,
           COUNT(*)                                                  AS SoPhieuTra,
           SUM(ISNULL(TongTienHang, 0) - ISNULL(TongTienDaHoan, 0))  AS TongTraChuaTru
    FROM BAN_TraHangBan
    WHERE TrangThai = 2
    GROUP BY IDKhachHang
)
SELECT
    kh.TenKhachHang,
    tr.SoPhieuTra,
    ISNULL(b.TongBan, 0)                                        AS TongBan,
    ISNULL(t.TongThu, 0)                                        AS TongThu,
    ISNULL(b.TongBan, 0) - ISNULL(t.TongThu, 0)                 AS CongNo_ManHinh,
    tr.TongTraChuaTru                                           AS ChenhLech,
    ISNULL(b.TongBan, 0) - ISNULL(t.TongThu, 0) - tr.TongTraChuaTru AS CongNo_DungRa
FROM Tra tr
INNER JOIN NS_KhachHang kh ON kh.ID = tr.IDKhachHang
LEFT JOIN Ban b ON b.IDKhachHang = tr.IDKhachHang
LEFT JOIN Thu t ON t.IDKhachHang = tr.IDKhachHang
WHERE tr.TongTraChuaTru > 0
ORDER BY tr.TongTraChuaTru DESC;
GO
