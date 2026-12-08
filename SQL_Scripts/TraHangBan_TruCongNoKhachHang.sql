-- ==============================================================================
-- Script : TraHangBan_TruCongNoKhachHang.sql
-- Mục đích:
--   Khi phiếu TRẢ HÀNG BÁN được ghi sổ thì công nợ khách hàng phải giảm,
--   và màn hình Công nợ khách hàng có thêm 1 dòng "TRẢ HÀNG" để tính công nợ.
--
--   1. Sao lưu nội dung các SP sẽ bị thay đổi (bảng SYS_SaoLuuStoredProcedure).
--   2. Thêm cột BAN_TraHangBan.SoTienTruCongNo / NgayTruCongNo
--      = "dòng công nợ" của phiếu trả hàng (NULL = chưa trừ công nợ).
--   3. Tạo SP sp_BAN_TraHangBan_CapNhatCongNo: tính và ghi số tiền trừ công nợ
--      (ứng dụng gọi khi Ghi sổ / Hủy / Sửa phiếu; gọi tay để xử lý dữ liệu cũ).
--   4. Cập nhật các SP công nợ khách hàng để trừ tiền trả hàng:
--        sp_CongNoKhachHang_GetList, sp_CongNoKhachHang_GetDetail,
--        sp_CongNoKhachHang_ExportSP02, sp_BaoCao_DoiChieuCongNoKhachHang
--   5. XỬ LÝ DỮ LIỆU CŨ: trừ công nợ cho các phiếu trả hàng đã ghi sổ trước đây.
--
-- Cách chạy:
--   - Chạy script này TRƯỚC khi deploy bản code mới (code mới gọi SP ở mục 3).
--   - Chạy lại nhiều lần vẫn an toàn (không trừ công nợ 2 lần).
--   - Sau khi deploy code, có thể chạy lại mục 5 để chắc chắn không còn phiếu sót:
--         EXEC sp_BAN_TraHangBan_CapNhatCongNo @ChiXem = 1;  -- chỉ xem
--         EXEC sp_BAN_TraHangBan_CapNhatCongNo;              -- cập nhật
-- ==============================================================================
USE [SalesWarehouseDB]
GO

-- ------------------------------------------------------------------------------
-- 1. SAO LƯU SP HIỆN TẠI (để khôi phục nếu cần)
--    Khôi phục: SELECT NoiDung FROM SYS_SaoLuuStoredProcedure WHERE TenSP = '...'
--               ORDER BY ID DESC  -> copy nội dung ra chạy lại.
-- ------------------------------------------------------------------------------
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
       N'Trước khi chạy TraHangBan_TruCongNoKhachHang.sql', GETDATE()
FROM sys.procedures p
WHERE p.name IN (
    'sp_CongNoKhachHang_GetList',
    'sp_CongNoKhachHang_GetDetail',
    'sp_CongNoKhachHang_ExportSP02',
    'sp_BaoCao_DoiChieuCongNoKhachHang'
);
GO

-- ------------------------------------------------------------------------------
-- 2. THÊM CỘT "DÒNG CÔNG NỢ" CHO PHIẾU TRẢ HÀNG
-- ------------------------------------------------------------------------------
IF COL_LENGTH('BAN_TraHangBan', 'SoTienTruCongNo') IS NULL
BEGIN
    ALTER TABLE BAN_TraHangBan ADD SoTienTruCongNo DECIMAL(18,2) NULL;
END
GO
IF COL_LENGTH('BAN_TraHangBan', 'NgayTruCongNo') IS NULL
BEGIN
    ALTER TABLE BAN_TraHangBan ADD NgayTruCongNo DATETIME NULL;
END
GO

-- ------------------------------------------------------------------------------
-- 3. SP TÍNH / GHI SỐ TIỀN TRỪ CÔNG NỢ CỦA PHIẾU TRẢ HÀNG
--    Số tiền trừ công nợ = Cộng tiền hàng trả (theo chi tiết)
--                        + Phí bốc xếp + Phí vận chuyển
--                        (= "Cần phải hoàn khách" trên phiếu)
--    Chỉ phiếu Đã ghi (TrangThai = 2) mới được trừ; phiếu nháp / đã hủy = NULL.
--    @ID     : NULL = xử lý toàn bộ phiếu; có giá trị = chỉ 1 phiếu
--    @ChiXem : 1 = chỉ liệt kê phiếu cần cập nhật, KHÔNG sửa dữ liệu
-- ------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE [dbo].[sp_BAN_TraHangBan_CapNhatCongNo]
    @ID     INT = NULL,
    @ChiXem BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        th.ID,
        th.SoChungTu,
        th.NgayChungTu,
        th.IDKhachHang,
        th.TrangThai,
        th.SoTienTruCongNo AS SoTienCu,
        CAST(CASE WHEN th.TrangThai = 2
                  THEN ISNULL(ct.TongThanhTien, 0) + ISNULL(th.PhiBocXep, 0) + ISNULL(th.PhiVanChuyen, 0)
             END AS DECIMAL(18,2)) AS SoTienMoi
    INTO #TinhLai
    FROM BAN_TraHangBan th
    OUTER APPLY (
        SELECT SUM(ISNULL(c.ThanhTien, 0)) AS TongThanhTien
        FROM BAN_TraHangBanChiTiet c
        WHERE c.IDTraHang = th.ID
    ) ct
    WHERE (@ID IS NULL OR th.ID = @ID);

    -- Bỏ các phiếu đã đúng (không cần cập nhật)
    DELETE FROM #TinhLai
    WHERE (SoTienCu IS NULL AND SoTienMoi IS NULL)
       OR (SoTienCu = SoTienMoi);

    IF @ChiXem = 0
    BEGIN
        -- 1 câu UPDATE => nguyên tử; khi gọi từ ứng dụng nằm chung transaction Ghi sổ / Hủy / Sửa
        UPDATE th
        SET SoTienTruCongNo = t.SoTienMoi,
            NgayTruCongNo   = CASE WHEN t.SoTienMoi IS NULL THEN NULL
                                   ELSE ISNULL(th.NgayTruCongNo, GETDATE()) END
        FROM BAN_TraHangBan th
        INNER JOIN #TinhLai t ON t.ID = th.ID;
    END

    SELECT
        t.SoChungTu                              AS SoPhieuTra,
        CONVERT(VARCHAR(10), t.NgayChungTu, 103) AS NgayTra,
        kh.TenKhachHang,
        CASE t.TrangThai WHEN 1 THEN N'Lưu nháp' WHEN 2 THEN N'Đã ghi' WHEN 3 THEN N'Đã hủy'
                         ELSE CAST(t.TrangThai AS NVARCHAR(10)) END AS TrangThaiPhieu,
        t.SoTienCu                               AS SoTienTruCongNo_Cu,
        t.SoTienMoi                              AS SoTienTruCongNo_Moi,
        CASE WHEN t.SoTienCu IS NULL  THEN N'Trừ công nợ (trước đây chưa trừ)'
             WHEN t.SoTienMoi IS NULL THEN N'Bỏ trừ công nợ (phiếu không còn Đã ghi)'
             ELSE N'Cập nhật lại số tiền trừ công nợ' END AS NoiDung,
        CASE WHEN @ChiXem = 1 THEN N'Chưa cập nhật (chế độ xem)' ELSE N'Đã cập nhật' END AS KetQua
    FROM #TinhLai t
    LEFT JOIN NS_KhachHang kh ON kh.ID = t.IDKhachHang
    ORDER BY t.NgayChungTu, t.SoChungTu;
END
GO

-- ------------------------------------------------------------------------------
-- 4. CẬP NHẬT CÁC SP CÔNG NỢ KHÁCH HÀNG (trừ tiền trả hàng)
-- ------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_CongNoKhachHang_GetList
    @TuNgay         DATETIME        = NULL,
    @DenNgay        DATETIME        = NULL,
    @IDKhachHang    INT             = NULL,
    @TrangThaiCongNo INT            = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @TuNgayDate DATE = CAST(@TuNgay AS DATE);
    DECLARE @DenNgayDate DATE = CAST(@DenNgay AS DATE);

    ;WITH TraHangTheoDon AS (
        -- Tiền trả hàng đã trừ công nợ, gom theo đơn hàng
        SELECT th.IDDonDatHang, SUM(th.SoTienTruCongNo) AS TienTraHang
        FROM BAN_TraHangBan th
        WHERE th.TrangThai = 2 AND th.SoTienTruCongNo IS NOT NULL AND th.IDDonDatHang IS NOT NULL
        GROUP BY th.IDDonDatHang
    ),
    InvoicePaid AS (
        SELECT
            bh.ID AS IDChungTuBanHang,
            bh.IDKhachHang,
            bh.NgayChungTu,
            bh.TongCong,
            ISNULL((
                SELECT SUM(ct.SoTienPhanBo)
                FROM KT_PhieuThuChiTiet ct
                INNER JOIN KT_PhieuThu pt ON ct.IDPhieuThu = pt.ID
                WHERE ct.IDChungTuBanHang = bh.ID AND pt.TrangThai = 2 AND ct.LoaiThu IN (1, 3)
            ), 0) AS DaThuInvoice,
            -- Trả hàng của đơn được trừ vào chứng từ bán đầu tiên (ID nhỏ nhất) của đơn đó
            CASE WHEN bh.ID = (SELECT MIN(x.ID) FROM BAN_ChungTuBanHang x
                               WHERE x.IDDonDatHang = bh.IDDonDatHang AND x.IsDeleted = 0 AND x.TrangThai = 2)
                 THEN ISNULL(thd.TienTraHang, 0) ELSE 0 END AS TraHangInvoice
        FROM BAN_ChungTuBanHang bh
        LEFT JOIN TraHangTheoDon thd ON thd.IDDonDatHang = bh.IDDonDatHang
        WHERE bh.IsDeleted = 0 AND bh.TrangThai = 2
    ),
    OverduePerCustomer AS (
        SELECT
            IDKhachHang,
            SUM(CASE WHEN DATEDIFF(day, NgayChungTu, GETDATE()) > 30 AND (TongCong - DaThuInvoice - TraHangInvoice) > 0
                     THEN (TongCong - DaThuInvoice - TraHangInvoice) ELSE 0 END) AS TienQuaHan
        FROM InvoicePaid
        GROUP BY IDKhachHang
    ),
    CustomerSummary AS (
        SELECT 
            kh.ID AS IDKhachHang,
            kh.TenKhachHang,
            ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')) AS TenNhanVienPhuTrach,
            ISNULL(tt.TenTinhThanh, '') AS TenTinh,
            kh.SoDienThoai AS DienThoai,

            -- 1. Tồn đầu kỳ: (Tổng nợ bán hàng trước @TuNgay) - (Tổng trả hàng trước @TuNgay) - (Tổng đã thu trước @TuNgay)
            ISNULL((
                SELECT SUM(bh.TongCong)
                FROM BAN_ChungTuBanHang bh
                WHERE bh.IDKhachHang = kh.ID
                  AND bh.IsDeleted = 0
                  AND bh.TrangThai = 2
                  AND (@TuNgayDate IS NOT NULL AND CAST(bh.NgayChungTu AS DATE) < @TuNgayDate)
            ), 0)
            -
            ISNULL((
                SELECT SUM(th.SoTienTruCongNo)
                FROM BAN_TraHangBan th
                WHERE th.IDKhachHang = kh.ID
                  AND th.TrangThai = 2
                  AND th.SoTienTruCongNo IS NOT NULL
                  AND (@TuNgayDate IS NOT NULL AND CAST(th.NgayChungTu AS DATE) < @TuNgayDate)
            ), 0)
            -
            ISNULL((
                SELECT SUM(pt.SoTienThu) 
                FROM KT_PhieuThu pt 
                WHERE pt.IDKhachHang = kh.ID 
                  AND pt.TrangThai = 2 
                  AND (@TuNgayDate IS NOT NULL AND CAST(pt.NgayThu AS DATE) < @TuNgayDate)
            ), 0) AS TonDauKy,

            -- 2. Doanh thu trong kỳ: Phát sinh nợ bán hàng từ @TuNgay đến @DenNgay
            ISNULL((
                SELECT SUM(bh.TongCong) 
                FROM BAN_ChungTuBanHang bh 
                WHERE bh.IDKhachHang = kh.ID 
                  AND bh.IsDeleted = 0 
                  AND bh.TrangThai = 2 
                  AND (@TuNgayDate IS NULL OR CAST(bh.NgayChungTu AS DATE) >= @TuNgayDate)
                  AND (@DenNgayDate IS NULL OR CAST(bh.NgayChungTu AS DATE) <= @DenNgayDate)
            ), 0) AS DoanhThu,

            -- 2b. Trả hàng trong kỳ: phiếu trả hàng đã ghi sổ (giảm công nợ)
            ISNULL((
                SELECT SUM(th.SoTienTruCongNo)
                FROM BAN_TraHangBan th
                WHERE th.IDKhachHang = kh.ID
                  AND th.TrangThai = 2
                  AND th.SoTienTruCongNo IS NOT NULL
                  AND (@TuNgayDate IS NULL OR CAST(th.NgayChungTu AS DATE) >= @TuNgayDate)
                  AND (@DenNgayDate IS NULL OR CAST(th.NgayChungTu AS DATE) <= @DenNgayDate)
            ), 0) AS TraHang,

            -- 3. Đã thu trong kỳ: Phát sinh có từ @TuNgay đến @DenNgay
            ISNULL((
                SELECT SUM(pt.SoTienThu) 
                FROM KT_PhieuThu pt 
                WHERE pt.IDKhachHang = kh.ID 
                  AND pt.TrangThai = 2 
                  AND (@TuNgayDate IS NULL OR CAST(pt.NgayThu AS DATE) >= @TuNgayDate)
                  AND (@DenNgayDate IS NULL OR CAST(pt.NgayThu AS DATE) <= @DenNgayDate)
            ), 0) AS DaThu,

            -- 4. Tiền quá hạn (> 30 ngày)
            ISNULL(od.TienQuaHan, 0) AS TienQuaHan

        FROM NS_KhachHang kh
        LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
        LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
        LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
        LEFT JOIN OverduePerCustomer od ON kh.ID = od.IDKhachHang
        WHERE (@IDKhachHang IS NULL OR kh.ID = @IDKhachHang)
    ),
    Calculated AS (
        SELECT 
            0 AS IDChungTuBanHang,
            CAST(NULL AS INT) AS IDDonDatHang,
            '' AS SoChungTu,
            CAST('1900-01-01' AS DATETIME) AS NgayChungTu,
            IDKhachHang,
            TenKhachHang,
            TenNhanVienPhuTrach,
            TenTinh,
            DienThoai,
            DoanhThu,
            TraHang,
            DaThu,
            (TonDauKy + DoanhThu - TraHang - DaThu) AS ConPhaiThu,
            TonDauKy,
            TienQuaHan
        FROM CustomerSummary
        WHERE TonDauKy <> 0 OR DoanhThu <> 0 OR TraHang <> 0 OR DaThu <> 0
           OR (TonDauKy + DoanhThu - TraHang - DaThu) <> 0
    )
    SELECT *
    FROM Calculated
    WHERE (
        @TrangThaiCongNo IS NULL
        OR (@TrangThaiCongNo = 1 AND ConPhaiThu > 0 AND TienQuaHan = 0)
        OR (@TrangThaiCongNo = 2 AND DaThu > 0 AND ConPhaiThu > 0)
        OR (@TrangThaiCongNo = 3 AND ConPhaiThu <= 0)
        OR (@TrangThaiCongNo = 4 AND TienQuaHan > 0)
    )
    ORDER BY ConPhaiThu DESC, TenKhachHang ASC;
END
GO

CREATE OR ALTER PROCEDURE sp_CongNoKhachHang_GetDetail
    @IDKhachHang    INT,
    @TuNgay         DATETIME        = NULL,
    @DenNgay        DATETIME        = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -- Calculate starting balance before @TuNgay
    DECLARE @StartBalance DECIMAL(18,0) = 0;

    SELECT @StartBalance = 
        ISNULL((SELECT SUM(bh.TongCong) FROM BAN_ChungTuBanHang bh WHERE bh.IDKhachHang = @IDKhachHang AND bh.IsDeleted = 0 AND bh.TrangThai = 2 AND (@TuNgay IS NULL OR CAST(bh.NgayChungTu AS DATE) < CAST(@TuNgay AS DATE))), 0)
        -
        ISNULL((SELECT SUM(th.SoTienTruCongNo) FROM BAN_TraHangBan th WHERE th.IDKhachHang = @IDKhachHang AND th.TrangThai = 2 AND th.SoTienTruCongNo IS NOT NULL AND (@TuNgay IS NULL OR CAST(th.NgayChungTu AS DATE) < CAST(@TuNgay AS DATE))), 0)
        -
        ISNULL((SELECT SUM(pt.SoTienThu) FROM KT_PhieuThu pt WHERE pt.IDKhachHang = @IDKhachHang AND pt.TrangThai = 2 AND (@TuNgay IS NULL OR CAST(pt.NgayThu AS DATE) < CAST(@TuNgay AS DATE))), 0);

    -- Temp table to collect transactions
    CREATE TABLE #Ledger (
        SortDate DATETIME,
        Ngay VARCHAR(10),
        SoChungTu NVARCHAR(50),
        LoaiChungTu NVARCHAR(50),
        DienGiai NVARCHAR(500),
        PhaiThu DECIMAL(18,0),
        ThanhToan DECIMAL(18,0),
        SortOrder INT
    );

    -- 1. Insert opening balance row
    INSERT INTO #Ledger (SortDate, Ngay, SoChungTu, LoaiChungTu, DienGiai, PhaiThu, ThanhToan, SortOrder)
    VALUES (
        ISNULL(@TuNgay, '1900-01-01'),
        COALESCE(CONVERT(VARCHAR(10), @TuNgay, 103), '01/01/1900'),
        '-',
        N'Số dư đầu kỳ',
        N'Chuyển sang từ kỳ trước',
        0,
        0,
        1
    );

    -- 2. Invoices (Phải thu)
    INSERT INTO #Ledger (SortDate, Ngay, SoChungTu, LoaiChungTu, DienGiai, PhaiThu, ThanhToan, SortOrder)
    SELECT 
        CAST(bh.NgayChungTu AS DATETIME) + CAST(CAST(bh.NgayTao AS TIME) AS DATETIME),
        CONVERT(VARCHAR(10), bh.NgayChungTu, 103),
        bh.SoChungTu,
        N'BÁN HÀNG',
        N'Doanh thu bán hàng',
        bh.TongCong,
        0,
        2
    FROM BAN_ChungTuBanHang bh
    WHERE bh.IDKhachHang = @IDKhachHang
      AND bh.IsDeleted = 0
      AND bh.TrangThai = 2
      AND (@TuNgay IS NULL OR CAST(bh.NgayChungTu AS DATE) >= CAST(@TuNgay AS DATE))
      AND (@DenNgay IS NULL OR CAST(bh.NgayChungTu AS DATE) <= CAST(@DenNgay AS DATE));

    -- 2b. Trả hàng (giảm công nợ: Phải thu âm)
    INSERT INTO #Ledger (SortDate, Ngay, SoChungTu, LoaiChungTu, DienGiai, PhaiThu, ThanhToan, SortOrder)
    SELECT
        CAST(th.NgayChungTu AS DATETIME) + CAST(CAST(ISNULL(th.NgayTao, th.NgayChungTu) AS TIME) AS DATETIME),
        CONVERT(VARCHAR(10), th.NgayChungTu, 103),
        th.SoChungTu,
        N'TRẢ HÀNG',
        LEFT(N'Trả hàng' + ISNULL(N' đơn ' + dh.SoDonHang, N'') + ISNULL(N' - ' + NULLIF(LTRIM(RTRIM(th.LyDoTraHang)), N''), N''), 500),
        -th.SoTienTruCongNo,
        0,
        2
    FROM BAN_TraHangBan th
    LEFT JOIN NS_DonDatHang dh ON dh.ID = th.IDDonDatHang
    WHERE th.IDKhachHang = @IDKhachHang
      AND th.TrangThai = 2
      AND th.SoTienTruCongNo IS NOT NULL
      AND (@TuNgay IS NULL OR CAST(th.NgayChungTu AS DATE) >= CAST(@TuNgay AS DATE))
      AND (@DenNgay IS NULL OR CAST(th.NgayChungTu AS DATE) <= CAST(@DenNgay AS DATE));

    -- 3. Receipts (Thanh toán)
    INSERT INTO #Ledger (SortDate, Ngay, SoChungTu, LoaiChungTu, DienGiai, PhaiThu, ThanhToan, SortOrder)
    SELECT 
        CAST(pt.NgayThu AS DATETIME) + CAST(CAST(pt.NgayTao AS TIME) AS DATETIME),
        CONVERT(VARCHAR(10), pt.NgayThu, 103),
        pt.SoPhieuThu,
        N'PHIẾU THU',
        pt.DienGiai,
        0,
        pt.SoTienThu,
        2
    FROM KT_PhieuThu pt
    WHERE pt.IDKhachHang = @IDKhachHang
      AND pt.TrangThai = 2
      AND (@TuNgay IS NULL OR CAST(pt.NgayThu AS DATE) >= CAST(@TuNgay AS DATE))
      AND (@DenNgay IS NULL OR CAST(pt.NgayThu AS DATE) <= CAST(@DenNgay AS DATE));

    -- Select output with running balance
    ;WITH Sorted AS (
        SELECT 
            ROW_NUMBER() OVER (ORDER BY SortOrder ASC, SortDate ASC, SoChungTu ASC) AS RowNum,
            SortDate, Ngay, SoChungTu, LoaiChungTu, DienGiai, PhaiThu, ThanhToan
        FROM #Ledger
    )
    SELECT 
        Ngay,
        SoChungTu,
        LoaiChungTu,
        DienGiai,
        PhaiThu,
        ThanhToan,
        -- Running balance calculation using window function for O(N) performance
        @StartBalance + SUM(PhaiThu - ThanhToan) OVER (ORDER BY RowNum ROWS UNBOUNDED PRECEDING) AS ConLai
    FROM Sorted
    ORDER BY RowNum ASC;

    DROP TABLE #Ledger;
END
GO

CREATE OR ALTER PROCEDURE [dbo].[sp_CongNoKhachHang_ExportSP02]
    @TuNgay DATETIME = NULL,
    @DenNgay DATETIME = NULL,
    @IDKhachHang INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        kh.ID AS IDKhachHang,
        ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')) AS TenNhanVien,
        ISNULL(kh.TenKhuVuc, '') AS TenKhuVuc,
        ISNULL(tt.TenTinhThanh, kh.DiaChi) AS TinhThanh,
        kh.TenKhachHang,
        -- Đầu kỳ: Doanh thu trước TuNgay - Thu trước TuNgay
        ISNULL((
            SELECT SUM(ct.TongCong)
            FROM BAN_ChungTuBanHang ct
            WHERE ct.IDKhachHang = kh.ID AND ct.IsDeleted = 0 AND ct.TrangThai = 2
              AND (@TuNgay IS NULL OR ct.NgayChungTu < @TuNgay)
        ), 0) 
        - 
        ISNULL((
            SELECT SUM(th.SoTienTruCongNo)
            FROM BAN_TraHangBan th
            WHERE th.IDKhachHang = kh.ID AND th.TrangThai = 2 AND th.SoTienTruCongNo IS NOT NULL
              AND (@TuNgay IS NULL OR th.NgayChungTu < @TuNgay)
        ), 0)
        - 
        ISNULL((
            SELECT SUM(pt.SoTienThu)
            FROM BAN_PhieuThuKhachHang pt
            WHERE pt.IDKhachHang = kh.ID AND pt.IsDeleted = 0 AND pt.TrangThai = 2
              AND (@TuNgay IS NULL OR pt.NgayThu < @TuNgay)
        ), 0) AS DuDauKy,
        
        -- Doanh thu trong kỳ
        ISNULL((
            SELECT SUM(ct.TongCong)
            FROM BAN_ChungTuBanHang ct
            WHERE ct.IDKhachHang = kh.ID AND ct.IsDeleted = 0 AND ct.TrangThai = 2
              AND (@TuNgay IS NULL OR ct.NgayChungTu >= @TuNgay)
              AND (@DenNgay IS NULL OR ct.NgayChungTu <= @DenNgay)
        ), 0) AS DoanhThu,

        -- Trả hàng trong kỳ (phiếu trả hàng đã ghi sổ, giảm công nợ)
        ISNULL((
            SELECT SUM(th.SoTienTruCongNo)
            FROM BAN_TraHangBan th
            WHERE th.IDKhachHang = kh.ID AND th.TrangThai = 2 AND th.SoTienTruCongNo IS NOT NULL
              AND (@TuNgay IS NULL OR th.NgayChungTu >= @TuNgay)
              AND (@DenNgay IS NULL OR th.NgayChungTu <= @DenNgay)
        ), 0) AS TraHang,
        
        -- Thanh toán trong kỳ
        ISNULL((
            SELECT SUM(pt.SoTienThu)
            FROM BAN_PhieuThuKhachHang pt
            WHERE pt.IDKhachHang = kh.ID AND pt.IsDeleted = 0 AND pt.TrangThai = 2
              AND (@TuNgay IS NULL OR pt.NgayThu >= @TuNgay)
              AND (@DenNgay IS NULL OR pt.NgayThu <= @DenNgay)
        ), 0) AS ThanhToan,

        -- Khách thanh toán trước (Khách trả trước lũy kế tính đến DenNgay)
        ISNULL((
            SELECT SUM(CASE WHEN ct_pt.LoaiThu = 2 THEN ct_pt.SoTienPhanBo WHEN ct_pt.LoaiThu = 3 THEN -ct_pt.SoTienPhanBo ELSE 0 END)
            FROM KT_PhieuThuChiTiet ct_pt
            INNER JOIN KT_PhieuThu pt ON ct_pt.IDPhieuThu = pt.ID
            WHERE pt.TrangThai = 2 AND pt.IDKhachHang = kh.ID
              AND (@DenNgay IS NULL OR pt.NgayThu <= @DenNgay)
        ), 0) AS KhachThanhToanTruoc,
        
        -- Hàng chờ giao (Phiếu bán hàng ở trạng thái Đề nghị ghi / đang đi đường)
        ISNULL((
            SELECT SUM(ct.TongCong)
            FROM BAN_ChungTuBanHang ct
            WHERE ct.IDKhachHang = kh.ID AND ct.IsDeleted = 0 AND ct.TrangThai = 1
              AND (@TuNgay IS NULL OR ct.NgayChungTu >= @TuNgay)
              AND (@DenNgay IS NULL OR ct.NgayChungTu <= @DenNgay)
        ), 0) AS HangChoGiao,
        
        '' AS GhiChu
    FROM NS_KhachHang kh
    LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
    LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
    LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
    WHERE (@IDKhachHang IS NULL OR kh.ID = @IDKhachHang)
    ORDER BY kh.TenKhachHang;
END
GO

CREATE OR ALTER PROCEDURE sp_BaoCao_DoiChieuCongNoKhachHang
    @IDKhachHang INT = NULL,
    @TuNgay DATETIME,
    @DenNgay DATETIME,
    @SoChungTu NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -- 1. Tính nợ đầu kỳ
    DECLARE @NoDauKy DECIMAL(18,2) = 0;
    
    -- Tổng bán trước TuNgay
    DECLARE @TongBanDauKy DECIMAL(18,2) = 0;
    SELECT @TongBanDauKy = ISNULL(SUM(ct.TongSauThue), 0)
    FROM BAN_ChungTuBanHang bh
    INNER JOIN BAN_ChungTuBanHang_ChiTiet ct ON bh.ID = ct.IDChungTuBanHang
    WHERE bh.IsDeleted = 0 
      AND bh.TrangThai IN (1, 2)
      AND (@IDKhachHang IS NULL OR bh.IDKhachHang = @IDKhachHang)
      AND CAST(bh.NgayChungTu AS DATE) < CAST(@TuNgay AS DATE);

    -- Tổng trả hàng trước TuNgay
    DECLARE @TongTraDauKy DECIMAL(18,2) = 0;
    SELECT @TongTraDauKy = ISNULL(SUM(ct.ThanhTien), 0)
    FROM BAN_TraHangBan th
    INNER JOIN BAN_TraHangBanChiTiet ct ON th.ID = ct.IDTraHang
    WHERE th.TrangThai = 2
      AND (@IDKhachHang IS NULL OR th.IDKhachHang = @IDKhachHang)
      AND CAST(th.NgayChungTu AS DATE) < CAST(@TuNgay AS DATE);

    -- Cộng phí bốc xếp + phí vận chuyển của phiếu trả (công ty chịu, cộng vào tiền hoàn khách)
    SELECT @TongTraDauKy = @TongTraDauKy + ISNULL(SUM(ISNULL(th.PhiBocXep, 0) + ISNULL(th.PhiVanChuyen, 0)), 0)
    FROM BAN_TraHangBan th
    WHERE th.TrangThai = 2
      AND (@IDKhachHang IS NULL OR th.IDKhachHang = @IDKhachHang)
      AND CAST(th.NgayChungTu AS DATE) < CAST(@TuNgay AS DATE);

    -- Tổng thu tiền trước TuNgay
    DECLARE @TongThuDauKy DECIMAL(18,2) = 0;
    SELECT @TongThuDauKy = ISNULL(SUM(SoTienThu), 0)
    FROM KT_PhieuThu
    WHERE TrangThai = 2
      AND (@IDKhachHang IS NULL OR IDKhachHang = @IDKhachHang)
      AND CAST(NgayThu AS DATE) < CAST(@TuNgay AS DATE);
      
    SET @NoDauKy = @TongBanDauKy - @TongTraDauKy - @TongThuDauKy;

    -- 2. Gom dữ liệu phát sinh trong kỳ
    CREATE TABLE #PhatSinh (
        STT INT IDENTITY(1,1),
        NgayPhatSinh DATETIME,
        SoChungTu NVARCHAR(50),
        TenNhanVien NVARCHAR(MAX),
        TenKhuVuc NVARCHAR(MAX),
        TenTinh NVARCHAR(MAX),
        TenKhachHang NVARCHAR(MAX),
        LoaiPhatSinh NVARCHAR(100),
        MaSanPham NVARCHAR(50),
        TenSanPham NVARCHAR(MAX),
        DienGiai NVARCHAR(MAX),
        SoLuongBan DECIMAL(18,2),
        DonGiaBan DECIMAL(18,2),
        PhaiThu DECIMAL(18,2),
        DaThanhToan DECIMAL(18,2),
        ConNoLuyKe DECIMAL(18,2),
        GhiChu NVARCHAR(MAX),
        LoaiDong INT, -- 0: Nợ đầu kỳ, 1: Bán hàng, 2: Trả hàng, 3: Thu tiền
        ThuTuSapXep INT,
        IDPhatSinh INT
    );

    -- Insert Nợ đầu kỳ
    INSERT INTO #PhatSinh (
        NgayPhatSinh, SoChungTu, TenNhanVien, TenKhuVuc, TenTinh, TenKhachHang, LoaiPhatSinh, MaSanPham, TenSanPham, DienGiai, 
        SoLuongBan, DonGiaBan, PhaiThu, DaThanhToan, ConNoLuyKe, GhiChu, 
        LoaiDong, ThuTuSapXep, IDPhatSinh
    )
    VALUES (
        DATEADD(day, -1, @TuNgay), '', '', '', '', '', N'Nợ đầu kỳ', '', N'Nợ đầu kỳ', '', 
        0, 0, 0, 0, @NoDauKy, '', 
        0, 0, 0
    );

    -- Insert Phiếu Bán hàng
    INSERT INTO #PhatSinh (
        NgayPhatSinh, SoChungTu, TenNhanVien, TenKhuVuc, TenTinh, TenKhachHang, LoaiPhatSinh, MaSanPham, TenSanPham, DienGiai, 
        SoLuongBan, DonGiaBan, PhaiThu, DaThanhToan, ConNoLuyKe, GhiChu, 
        LoaiDong, ThuTuSapXep, IDPhatSinh
    )
    SELECT 
        bh.NgayChungTu,
        bh.SoChungTu,
        ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')),
        ISNULL(kh.DiaChi, ''),
        ISNULL(tt.TenTinhThanh, kh.DiaChi),
        kh.TenKhachHang,
        CASE WHEN bh.TrangThai = 1 THEN N'Bán hàng (Đề nghị ghi)' ELSE N'Bán hàng' END,
        sp.MaSanPham,
        sp.TenSanPham,
        ct.GhiChu,
        ct.SoLuong,
        ct.DonGia,
        ct.TongSauThue,
        0,
        0,
        ct.GhiChu,
        1,
        1,
        bh.ID
    FROM BAN_ChungTuBanHang bh
    INNER JOIN BAN_ChungTuBanHang_ChiTiet ct ON bh.ID = ct.IDChungTuBanHang
    LEFT JOIN NS_KhachHang kh ON bh.IDKhachHang = kh.ID
    LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
    LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
    LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
    LEFT JOIN DM_SanPham sp ON ct.IDSanPham = sp.ID
    WHERE bh.IsDeleted = 0 
      AND bh.TrangThai IN (1, 2)
      AND (@IDKhachHang IS NULL OR bh.IDKhachHang = @IDKhachHang)
      AND (@SoChungTu IS NULL OR @SoChungTu = '' OR bh.SoChungTu LIKE '%' + @SoChungTu + '%')
      AND CAST(bh.NgayChungTu AS DATE) >= CAST(@TuNgay AS DATE)
      AND CAST(bh.NgayChungTu AS DATE) <= CAST(@DenNgay AS DATE);

    -- Insert Trả hàng bán
    INSERT INTO #PhatSinh (
        NgayPhatSinh, SoChungTu, TenNhanVien, TenKhuVuc, TenTinh, TenKhachHang, LoaiPhatSinh, MaSanPham, TenSanPham, DienGiai, 
        SoLuongBan, DonGiaBan, PhaiThu, DaThanhToan, ConNoLuyKe, GhiChu, 
        LoaiDong, ThuTuSapXep, IDPhatSinh
    )
    SELECT 
        th.NgayChungTu,
        th.SoChungTu,
        ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')),
        ISNULL(kh.DiaChi, ''),
        ISNULL(tt.TenTinhThanh, kh.DiaChi),
        kh.TenKhachHang,
        N'Trả hàng bán',
        sp.MaSanPham,
        sp.TenSanPham,
        ct.GhiChu,
        -ct.SoLuongTra,
        ct.DonGia,
        -ct.ThanhTien,
        0,
        0,
        ct.GhiChu,
        2,
        1,
        th.ID
    FROM BAN_TraHangBan th
    INNER JOIN BAN_TraHangBanChiTiet ct ON th.ID = ct.IDTraHang
    LEFT JOIN NS_KhachHang kh ON th.IDKhachHang = kh.ID
    LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
    LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
    LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
    LEFT JOIN DM_SanPham sp ON ct.IDSanPham = sp.ID
    WHERE th.TrangThai = 2
      AND (@IDKhachHang IS NULL OR th.IDKhachHang = @IDKhachHang)
      AND (@SoChungTu IS NULL OR @SoChungTu = '' OR th.SoChungTu LIKE '%' + @SoChungTu + '%')
      AND CAST(th.NgayChungTu AS DATE) >= CAST(@TuNgay AS DATE)
      AND CAST(th.NgayChungTu AS DATE) <= CAST(@DenNgay AS DATE);

    -- Insert Phí bốc xếp / vận chuyển của phiếu trả hàng (1 dòng / phiếu, chỉ khi có phí)
    INSERT INTO #PhatSinh (
        NgayPhatSinh, SoChungTu, TenNhanVien, TenKhuVuc, TenTinh, TenKhachHang, LoaiPhatSinh, MaSanPham, TenSanPham, DienGiai, 
        SoLuongBan, DonGiaBan, PhaiThu, DaThanhToan, ConNoLuyKe, GhiChu, 
        LoaiDong, ThuTuSapXep, IDPhatSinh
    )
    SELECT 
        th.NgayChungTu,
        th.SoChungTu,
        ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')),
        ISNULL(kh.DiaChi, ''),
        ISNULL(tt.TenTinhThanh, kh.DiaChi),
        kh.TenKhachHang,
        N'Trả hàng bán',
        '',
        N'Phí bốc xếp / vận chuyển trả hàng',
        N'Phí bốc xếp: ' + FORMAT(ISNULL(th.PhiBocXep, 0), 'N0', 'vi-VN')
            + N'; Phí vận chuyển: ' + FORMAT(ISNULL(th.PhiVanChuyen, 0), 'N0', 'vi-VN'),
        0,
        0,
        -(ISNULL(th.PhiBocXep, 0) + ISNULL(th.PhiVanChuyen, 0)),
        0,
        0,
        '',
        2,
        1,
        th.ID
    FROM BAN_TraHangBan th
    LEFT JOIN NS_KhachHang kh ON th.IDKhachHang = kh.ID
    LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
    LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
    LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
    WHERE th.TrangThai = 2
      AND ISNULL(th.PhiBocXep, 0) + ISNULL(th.PhiVanChuyen, 0) <> 0
      AND (@IDKhachHang IS NULL OR th.IDKhachHang = @IDKhachHang)
      AND (@SoChungTu IS NULL OR @SoChungTu = '' OR th.SoChungTu LIKE '%' + @SoChungTu + '%')
      AND CAST(th.NgayChungTu AS DATE) >= CAST(@TuNgay AS DATE)
      AND CAST(th.NgayChungTu AS DATE) <= CAST(@DenNgay AS DATE);

    -- Insert Phiếu Thu tiền khách hàng
    INSERT INTO #PhatSinh (
        NgayPhatSinh, SoChungTu, TenNhanVien, TenKhuVuc, TenTinh, TenKhachHang, LoaiPhatSinh, MaSanPham, TenSanPham, DienGiai, 
        SoLuongBan, DonGiaBan, PhaiThu, DaThanhToan, ConNoLuyKe, GhiChu, 
        LoaiDong, ThuTuSapXep, IDPhatSinh
    )
    SELECT 
        pt.NgayThu,
        pt.SoPhieuThu,
        ISNULL(nv.HoTen, ISNULL(LTRIM(RTRIM(ISNULL(ns.HoDem, '') + ' ' + ISNULL(ns.Ten, ''))), '')),
        ISNULL(kh.DiaChi, ''),
        ISNULL(tt.TenTinhThanh, kh.DiaChi),
        kh.TenKhachHang,
        N'Thu tiền khách hàng',
        '',
        ISNULL(pt.DienGiai, N'Thu tiền khách hàng'),
        pt.DienGiai,
        0,
        0,
        0,
        pt.SoTienThu,
        0,
        pt.DienGiai,
        3,
        1,
        pt.ID
    FROM KT_PhieuThu pt
    LEFT JOIN NS_KhachHang kh ON pt.IDKhachHang = kh.ID
    LEFT JOIN NS_NhanVien nv ON kh.IDNhanVien = nv.ID
    LEFT JOIN NS_NhanSu ns ON kh.IDNhanVien = ns.ID
    LEFT JOIN DM_TinhThanh tt ON kh.IDTinhThanh = tt.ID
    WHERE pt.TrangThai = 2
      AND (@IDKhachHang IS NULL OR pt.IDKhachHang = @IDKhachHang)
      AND (@SoChungTu IS NULL OR @SoChungTu = '' OR pt.SoPhieuThu LIKE '%' + @SoChungTu + '%')
      AND CAST(pt.NgayThu AS DATE) >= CAST(@TuNgay AS DATE)
      AND CAST(pt.NgayThu AS DATE) <= CAST(@DenNgay AS DATE);

    -- 3. Tính lũy kế và trả về
    SELECT 
        ROW_NUMBER() OVER(ORDER BY ThuTuSapXep ASC, CAST(NgayPhatSinh AS DATE) ASC, LoaiDong ASC, SoChungTu ASC, IDPhatSinh ASC, STT ASC) AS STT,
        NgayPhatSinh,
        SoChungTu,
        TenNhanVien,
        TenKhuVuc,
        TenTinh,
        TenKhachHang,
        LoaiPhatSinh,
        MaSanPham,
        TenSanPham,
        DienGiai,
        SoLuongBan,
        DonGiaBan,
        PhaiThu,
        DaThanhToan,
        @NoDauKy + SUM(PhaiThu - DaThanhToan) OVER(
            ORDER BY ThuTuSapXep ASC, CAST(NgayPhatSinh AS DATE) ASC, LoaiDong ASC, SoChungTu ASC, IDPhatSinh ASC, STT ASC
            ROWS UNBOUNDED PRECEDING
        ) AS ConNoLuyKe,
        GhiChu,
        LoaiDong,
        ThuTuSapXep,
        IDPhatSinh
    FROM #PhatSinh
    ORDER BY STT ASC;

    DROP TABLE #PhatSinh;
END
GO

-- ------------------------------------------------------------------------------
-- 5. XỬ LÝ DỮ LIỆU TRẢ HÀNG CHƯA CẬP NHẬT CÔNG NỢ
--    Kết quả trả về: danh sách phiếu vừa được trừ / chỉnh công nợ.
-- ------------------------------------------------------------------------------
EXEC sp_BAN_TraHangBan_CapNhatCongNo;
GO
