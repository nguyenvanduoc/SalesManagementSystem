-- ==============================================================================
-- Script : CongNoVanChuyen_BoPhieuDeNghiGhi.sql
-- Mục đích: Màn hình CÔNG NỢ VẬN TẢI chỉ tính phiếu nhập kho ĐÃ GHI (TrangThai = 2),
--           bỏ các phiếu ĐỀ NGHỊ GHI (TrangThai = 1) ra khỏi công nợ.
--
--   1. Sao lưu SP hiện tại vào bảng SYS_SaoLuuStoredProcedure.
--   2. Cập nhật sp_BaoCao_CongNoVanChuyen_GetList.
--
-- Chỉ cần chạy script này, KHÔNG cần publish lại code.
-- Chạy lại nhiều lần vẫn an toàn.
-- Khôi phục: SELECT TOP 1 NoiDung FROM SYS_SaoLuuStoredProcedure
--            WHERE TenSP = 'sp_BaoCao_CongNoVanChuyen_GetList' ORDER BY ID DESC
--            -> copy nội dung ra chạy lại.
-- ==============================================================================
USE [SalesWarehouseDB]
GO

-- 1. SAO LƯU SP HIỆN TẠI
IF OBJECT_ID('dbo.SYS_SaoLuuStoredProcedure', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.SYS_SaoLuuStoredProcedure (
        ID           INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        TenSP        NVARCHAR(200) NULL,
        NoiDung      NVARCHAR(MAX) NULL,
        GhiChu       NVARCHAR(500) NULL,
        NgayTao      DATETIME NULL,
        NguoiTao     INT NULL,
        NgayCapNhat  DATETIME NULL,
        NguoiCapNhat INT NULL
    );
END
GO

INSERT INTO dbo.SYS_SaoLuuStoredProcedure (TenSP, NoiDung, GhiChu, NgayTao)
SELECT p.name, OBJECT_DEFINITION(p.object_id),
       N'Trước khi chạy CongNoVanChuyen_BoPhieuDeNghiGhi.sql', GETDATE()
FROM sys.procedures p
WHERE p.name = 'sp_BaoCao_CongNoVanChuyen_GetList';
GO

-- 2. CẬP NHẬT SP: chỉ lấy phiếu nhập Đã ghi
CREATE OR ALTER PROCEDURE dbo.sp_BaoCao_CongNoVanChuyen_GetList
    @IDPhuongTien INT = NULL,
    @HoTenTaiXe NVARCHAR(255) = NULL,
    @TuNgay DATETIME = NULL,
    @DenNgay DATETIME = NULL,
    @SoPhieuNhap NVARCHAR(50) = NULL,
    @TrangThaiThanhToan INT = NULL,
    @PageIndex INT = 1,
    @PageSize INT = 20
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Offset INT = (@PageIndex - 1) * @PageSize;

    WITH CTE AS (
        SELECT 
            pn.ID AS IDPhieuNhap,
            pn.SoChungTu AS SoPhieuNhap,
            pn.NgayNhap,
            pn.NgayGiaoHang,
            ISNULL((
                SELECT SUM(ISNULL(ct.DonGiaVanChuyen, 0) * ISNULL(ct.SoLuong, 0)) 
                FROM KHO_PhieuNhap_ChiTiet ct 
                WHERE ct.IDPhieuNhap = pn.ID
            ), ISNULL(pn.TienVanChuyen, 0)) AS TongTienVanChuyen,
            pt.TenPhuongTien AS TenPhuongTien,
            pn.TenNguoiGiao,
            pn.TenNguoiNhan,
            pn.HoTenTaiXe,
            ISNULL((
                SELECT SUM(ct.SoTienPhanBo)
                FROM KT_PhieuChiChiTiet ct
                INNER JOIN KT_PhieuChi pc ON ct.IDPhieuChi = pc.ID
                WHERE ct.IDPhieuNhap = pn.ID 
                  AND ct.LoaiChi = 1
                  AND pc.IsDeleted = 0 
                  AND pc.TrangThai = 2
                  AND pc.IDPhuongTien IS NOT NULL
            ), 0) AS DaThanhToanVanChuyen,
            (
                SELECT STRING_AGG(pc.SoPhieuChi, ', ')
                FROM KT_PhieuChiChiTiet ct
                INNER JOIN KT_PhieuChi pc ON ct.IDPhieuChi = pc.ID
                WHERE ct.IDPhieuNhap = pn.ID 
                  AND ct.LoaiChi = 1
                  AND pc.IsDeleted = 0 
                  AND pc.TrangThai = 2
                  AND pc.IDPhuongTien IS NOT NULL
            ) AS SoPhieuChiList
        FROM KHO_PhieuNhap pn
        LEFT JOIN DM_PhuongTien pt ON pn.IDPhuongTien = pt.ID
        WHERE (@IDPhuongTien IS NULL OR pn.IDPhuongTien = @IDPhuongTien)
          AND (@HoTenTaiXe IS NULL OR pn.HoTenTaiXe LIKE '%' + @HoTenTaiXe + '%' OR pn.TenNguoiGiao LIKE '%' + @HoTenTaiXe + '%' OR pn.TenNguoiNhan LIKE '%' + @HoTenTaiXe + '%')
          AND pn.IsDeleted = 0
          -- Chỉ phiếu nhập Đã ghi (2) mới phát sinh công nợ vận tải.
          -- Phiếu Đề nghị ghi (1) chưa được duyệt => không đưa vào công nợ.
          AND pn.TrangThai = 2
          AND (@SoPhieuNhap IS NULL OR pn.SoChungTu LIKE '%' + @SoPhieuNhap + '%')
          AND (@TuNgay IS NULL OR CAST(pn.NgayNhap AS DATE) >= CAST(@TuNgay AS DATE))
          AND (@DenNgay IS NULL OR CAST(pn.NgayNhap AS DATE) <= CAST(@DenNgay AS DATE))
    ),
    Filtered AS (
        SELECT *, 
               (TongTienVanChuyen - DaThanhToanVanChuyen) AS ConLaiVanChuyen
        FROM CTE
        WHERE TongTienVanChuyen > 0 
          AND (@TrangThaiThanhToan IS NULL OR 
               (@TrangThaiThanhToan = 0 AND DaThanhToanVanChuyen = 0) OR
               (@TrangThaiThanhToan = 1 AND DaThanhToanVanChuyen > 0 AND (TongTienVanChuyen - DaThanhToanVanChuyen) > 0) OR
               (@TrangThaiThanhToan = 2 AND (TongTienVanChuyen - DaThanhToanVanChuyen) <= 0))
    ),
    WithLuyKe AS (
        SELECT *,
               SUM(ConLaiVanChuyen) OVER (
                   ORDER BY NgayNhap ASC, SoPhieuNhap ASC, IDPhieuNhap ASC
                   ROWS UNBOUNDED PRECEDING
               ) AS ConNoLuyKe,
               COUNT(1) OVER() AS TotalRow
        FROM Filtered
    )
    SELECT *
    FROM WithLuyKe
    ORDER BY NgayNhap ASC, SoPhieuNhap ASC, IDPhieuNhap ASC
    OFFSET @Offset ROWS FETCH NEXT @PageSize ROWS ONLY;
END
GO

-- 3. KIỂM TRA: các phiếu Đề nghị ghi có tiền vận chuyển (từ nay KHÔNG còn nằm trong công nợ vận tải)
SELECT pn.SoChungTu AS SoPhieuNhap, CONVERT(VARCHAR(10), pn.NgayNhap, 103) AS NgayNhap,
       pt.TenPhuongTien,
       ISNULL((SELECT SUM(ISNULL(ct.DonGiaVanChuyen, 0) * ISNULL(ct.SoLuong, 0))
               FROM KHO_PhieuNhap_ChiTiet ct WHERE ct.IDPhieuNhap = pn.ID), ISNULL(pn.TienVanChuyen, 0)) AS TongTienVanChuyen
FROM KHO_PhieuNhap pn
LEFT JOIN DM_PhuongTien pt ON pn.IDPhuongTien = pt.ID
WHERE pn.IsDeleted = 0 AND pn.TrangThai = 1
  AND ISNULL((SELECT SUM(ISNULL(ct.DonGiaVanChuyen, 0) * ISNULL(ct.SoLuong, 0))
              FROM KHO_PhieuNhap_ChiTiet ct WHERE ct.IDPhieuNhap = pn.ID), ISNULL(pn.TienVanChuyen, 0)) > 0
ORDER BY pn.NgayNhap, pn.SoChungTu;
GO
