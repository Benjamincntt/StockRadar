using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using StockRadar.Api.Controllers;
using StockRadar.Application.Abstractions;
using StockRadar.Application.DTOs;
using StockRadar.Application.Options;
using StockRadar.Application.Services;
using StockRadar.Infrastructure.Identity;
using StockRadar.Infrastructure.Persistence;
using StockRadar.Infrastructure.Persistence.Entities;

namespace StockRadar.Tests.Security;

/// <summary>
/// Giữ đăng nhập bằng token làm mới (spec 022): cấp, xoay vòng, gia hạn 30 ngày, thu hồi, phát hiện dùng lại.
/// Dùng EF InMemory và đồng hồ giả; dữ liệu thử có tiền tố test-giu-dang-nhap-.
/// </summary>
public sealed class RefreshTokenTests
{
    private const string MatKhauThu = "test-giu-dang-nhap-mat-khau";
    private const string MayA = "test-giu-dang-nhap-may-a";
    private const string MayB = "test-giu-dang-nhap-may-b";
    private static readonly UserAccount NguoiDungThu = new(
        Guid.Parse("22222222-2222-2222-2222-222222222222"), "test-giu-dang-nhap-owner@example.test", MatKhauThu, "TEST giu dang nhap");

    private readonly string tenDb = Guid.NewGuid().ToString();
    private readonly DongHoGia dongHo = new(new DateTimeOffset(2026, 11, 26, 8, 0, 0, TimeSpan.Zero));
    private readonly JwtOptions cauHinhJwt = new();

    [Fact]
    public void CauHinhMacDinh_Token30Phut_LamMoi30Ngay_LechGio60Giay()
    {
        Assert.Equal(30, cauHinhJwt.ExpiryMinutes);
        Assert.Equal(30, cauHinhJwt.RefreshTokenDays);
        Assert.Equal(60, cauHinhJwt.ClockSkewSeconds);
    }

    [Fact]
    public async Task DangNhap_CoMaMay_CapTokenLamMoi_VaJwtCoMaPhien()
    {
        var ketQua = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);

        Assert.NotNull(ketQua);
        Assert.False(string.IsNullOrEmpty(ketQua.RefreshToken));
        Assert.Equal(dongHo.GetUtcNow().UtcDateTime.AddDays(30), ketQua.RefreshTokenExpiresAtUtc);
        var jwt = new JwtSecurityTokenHandler().ReadJwtToken(ketQua.Token);
        Assert.True(Guid.TryParse(jwt.Claims.Single(c => c.Type == AuthClaims.SessionId).Value, out _));
        Assert.InRange((jwt.ValidTo - DateTime.UtcNow).TotalMinutes, 29, 31);
    }

    [Fact]
    public async Task DangNhap_KhongMaMay_KhongCapTokenLamMoi()
    {
        var ketQua = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu);

        Assert.NotNull(ketQua);
        Assert.Null(ketQua.RefreshToken);
        await using var db = TaoDb();
        Assert.Equal(0, await db.RefreshTokens.CountAsync());
    }

    [Fact]
    public async Task DangNhap_TaiKhoanKhach_KhongCapTokenLamMoi()
    {
        var khach = new UserAccount(GuestUser.Id, "test-giu-dang-nhap-khach@example.test", MatKhauThu, "TEST khach");
        var ketQua = await TaoAuthService(khach).LoginAsync(khach.Email, MatKhauThu, MayA);

        Assert.NotNull(ketQua);
        Assert.Null(ketQua.RefreshToken);
    }

    [Fact]
    public async Task LamMoi_ThanhCong_DoiTokenMoi_GiaHan30NgayTuLucDung()
    {
        var auth = TaoAuthService();
        var dangNhap = await auth.LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        dongHo.TienThem(TimeSpan.FromDays(10));

        var lamMoi = await TaoAuthService().RefreshAsync(dangNhap!.RefreshToken!, MayA);

        Assert.NotNull(lamMoi);
        Assert.NotEqual(dangNhap.RefreshToken, lamMoi.RefreshToken);
        Assert.Equal(dongHo.GetUtcNow().UtcDateTime.AddDays(30), lamMoi.RefreshTokenExpiresAtUtc);
        Assert.NotNull(await TaoAuthService().RefreshAsync(lamMoi.RefreshToken!, MayA));
    }

    [Fact]
    public async Task LamMoi_TokenQuaHan30Ngay_BiTuChoi()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        dongHo.TienThem(TimeSpan.FromDays(30).Add(TimeSpan.FromSeconds(1)));

        Assert.Null(await TaoAuthService().RefreshAsync(dangNhap!.RefreshToken!, MayA));
    }

    [Fact]
    public async Task LamMoi_DungLaiTokenDaDoi_ThuHoiCaChuoi()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        var lamMoi = await TaoAuthService().RefreshAsync(dangNhap!.RefreshToken!, MayA);

        Assert.Null(await TaoAuthService().RefreshAsync(dangNhap.RefreshToken!, MayA));
        Assert.Null(await TaoAuthService().RefreshAsync(lamMoi!.RefreshToken!, MayA));
        await using var db = TaoDb();
        Assert.Contains(await db.RefreshTokens.ToListAsync(), token => token.RevokedReason == "reuse-detected");
    }

    [Fact]
    public async Task LamMoi_SaiMaMay_BiTuChoi_VaThuHoiChuoi()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);

        Assert.Null(await TaoAuthService().RefreshAsync(dangNhap!.RefreshToken!, MayB));
        Assert.Null(await TaoAuthService().RefreshAsync(dangNhap.RefreshToken!, MayA));
    }

    [Fact]
    public async Task LamMoi_TokenKhongTonTai_BiTuChoi()
        => Assert.Null(await TaoAuthService().RefreshAsync("test-giu-dang-nhap-token-bia", MayA));

    [Fact]
    public async Task ThuHoiPhien_ChiMayHienTai_MayKhacVanLamMoiDuoc()
    {
        var mayA = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        var mayB = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayB);

        Assert.True(await TaoAuthService().RevokeSessionAsync(NguoiDungThu.Id, LayMaPhien(mayA!.Token)));

        Assert.Null(await TaoAuthService().RefreshAsync(mayA.RefreshToken!, MayA));
        Assert.NotNull(await TaoAuthService().RefreshAsync(mayB!.RefreshToken!, MayB));
    }

    [Fact]
    public async Task ThuHoiPhien_CuaNguoiKhac_KhongThuHoiDuoc()
    {
        var mayA = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);

        Assert.False(await TaoAuthService().RevokeSessionAsync(Guid.NewGuid(), LayMaPhien(mayA!.Token)));
        Assert.NotNull(await TaoAuthService().RefreshAsync(mayA.RefreshToken!, MayA));
    }

    [Fact]
    public async Task ThuHoiMoiMay_TatCaPhienKhongLamMoiDuoc()
    {
        var mayA = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        var mayB = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayB);

        await TaoAuthService().RevokeAllSessionsAsync(NguoiDungThu.Id);

        Assert.Null(await TaoAuthService().RefreshAsync(mayA!.RefreshToken!, MayA));
        Assert.Null(await TaoAuthService().RefreshAsync(mayB!.RefreshToken!, MayB));
    }

    [Fact]
    public async Task ServerChiLuuBanBam_KhongLuuTokenGoc()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);

        await using var db = TaoDb();
        var dong = await db.RefreshTokens.SingleAsync();
        Assert.NotEqual(dangNhap!.RefreshToken, dong.TokenHash);
        Assert.Equal(64, dong.TokenHash.Length);
        Assert.Equal(EfRefreshTokenStore.HashToken(dangNhap.RefreshToken!), dong.TokenHash);
    }

    [Fact]
    public async Task HaiRequestLamMoiCungLuc_ToiDaMotRequestThanhCong()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);

        var ketQua = await Task.WhenAll(
            TaoAuthService().RefreshAsync(dangNhap!.RefreshToken!, MayA),
            TaoAuthService().RefreshAsync(dangNhap.RefreshToken!, MayA));

        Assert.True(ketQua.Count(lamMoi => lamMoi is not null) <= 1);
    }

    [Fact]
    public async Task Controller_LamMoiThieuMaMay_Tra400()
    {
        var ketQua = await TaoController(new ClaimsPrincipal()).RefreshToken(
            new RefreshTokenRequest("test-giu-dang-nhap-token", ""), CancellationToken.None);

        var loi = Assert.IsType<ObjectResult>(ketQua.Result);
        Assert.Equal(StatusCodes.Status400BadRequest, loi.StatusCode);
    }

    [Fact]
    public async Task Controller_LamMoiTokenSai_Tra401()
    {
        var ketQua = await TaoController(new ClaimsPrincipal()).RefreshToken(
            new RefreshTokenRequest("test-giu-dang-nhap-token-sai", MayA), CancellationToken.None);

        Assert.IsType<UnauthorizedResult>(ketQua.Result);
    }

    [Fact]
    public async Task Controller_ThuHoiKhiJwtKhongCoMaPhien_Tra409()
    {
        var nguoiDung = new ClaimsPrincipal(new ClaimsIdentity(
            [new Claim(ClaimTypes.NameIdentifier, NguoiDungThu.Id.ToString())], "test"));

        var ketQua = await TaoController(nguoiDung).RevokeToken(CancellationToken.None);

        var loi = Assert.IsType<ObjectResult>(ketQua);
        Assert.Equal(StatusCodes.Status409Conflict, loi.StatusCode);
    }

    [Fact]
    public async Task Controller_ThuHoiMayHienTai_Tra204_VaTokenLamMoiHetDung()
    {
        var dangNhap = await TaoAuthService().LoginAsync(NguoiDungThu.Email, MatKhauThu, MayA);
        var nguoiDung = new ClaimsPrincipal(new ClaimsIdentity(
        [
            new Claim(ClaimTypes.NameIdentifier, NguoiDungThu.Id.ToString()),
            new Claim(AuthClaims.SessionId, LayMaPhien(dangNhap!.Token).ToString())
        ], "test"));

        var ketQua = await TaoController(nguoiDung).RevokeToken(CancellationToken.None);

        Assert.IsType<NoContentResult>(ketQua);
        Assert.Null(await TaoAuthService().RefreshAsync(dangNhap.RefreshToken!, MayA));
    }

    [Fact]
    public void Controller_EndpointLamMoi_CoRateLimitRieng()
    {
        var thuocTinh = typeof(AuthController).GetMethod(nameof(AuthController.RefreshToken))!
            .GetCustomAttributes(typeof(EnableRateLimitingAttribute), false)
            .Cast<EnableRateLimitingAttribute>()
            .Single();

        Assert.Equal("lam-moi-phien", thuocTinh.PolicyName);
    }

    /// <summary>Tạo DbContext InMemory dùng chung tên DB của ca thử.</summary>
    /// <returns>DbContext mới.</returns>
    private ApplicationDbContext TaoDb() =>
        new(new DbContextOptionsBuilder<ApplicationDbContext>().UseInMemoryDatabase(tenDb).Options);

    /// <summary>Tạo AuthService thật với kho token làm mới thật, mỗi lần một DbContext riêng như mỗi request.</summary>
    /// <param name="nguoiDung">Tài khoản trong kho người dùng giả; mặc định là tài khoản thử.</param>
    /// <returns>AuthService.</returns>
    private AuthService TaoAuthService(UserAccount? nguoiDung = null)
    {
        var tuyChon = Options.Create(cauHinhJwt);
        return new AuthService(
            new KhoNguoiDungGia(nguoiDung ?? NguoiDungThu),
            new MatKhauGia(),
            new JwtTokenService(tuyChon),
            new EfRefreshTokenStore(TaoDb(), tuyChon, dongHo));
    }

    /// <summary>Tạo controller với người dùng hiện tại lấy từ ClaimsPrincipal đưa vào.</summary>
    /// <param name="nguoiDung">Người dùng gắn vào HttpContext.</param>
    /// <returns>AuthController.</returns>
    private AuthController TaoController(ClaimsPrincipal nguoiDung) =>
        new(TaoAuthService(), new NguoiDungHienTaiGia(NguoiDungThu.Id))
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext { User = nguoiDung } }
        };

    /// <summary>Đọc mã phiên trong claim sid của JWT.</summary>
    /// <param name="jwt">JWT truy cập.</param>
    /// <returns>Mã phiên.</returns>
    private static Guid LayMaPhien(string jwt) =>
        Guid.Parse(new JwtSecurityTokenHandler().ReadJwtToken(jwt).Claims.Single(c => c.Type == AuthClaims.SessionId).Value);

    private sealed class DongHoGia(DateTimeOffset batDau) : TimeProvider
    {
        private DateTimeOffset bayGio = batDau;

        /// <summary>Cho đồng hồ chạy tới trước một khoảng.</summary>
        /// <param name="khoang">Khoảng thời gian.</param>
        public void TienThem(TimeSpan khoang) => bayGio = bayGio.Add(khoang);

        public override DateTimeOffset GetUtcNow() => bayGio;
    }

    private sealed class KhoNguoiDungGia(UserAccount nguoiDung) : IUserRepository
    {
        public Task<UserAccount?> FindByEmailAsync(string email, CancellationToken cancellationToken = default)
            => Task.FromResult<UserAccount?>(email == nguoiDung.Email ? nguoiDung : null);

        public Task<UserAccount?> FindByIdAsync(Guid id, CancellationToken cancellationToken = default)
            => Task.FromResult<UserAccount?>(id == nguoiDung.Id ? nguoiDung : null);

        public Task<UserAccount> CreateAsync(string email, string passwordHash, string displayName, CancellationToken cancellationToken = default)
            => throw new NotSupportedException();

        public Task EnsureGuestUserAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;

        public Task EnsureAdminUserAsync(string passwordHash, CancellationToken cancellationToken = default) => Task.CompletedTask;
    }

    private sealed class MatKhauGia : IPasswordHasher
    {
        public string Hash(string password) => password;

        public bool Verify(string password, string hash) => password == hash;
    }

    private sealed class NguoiDungHienTaiGia(Guid userId) : ICurrentUserService
    {
        public Guid UserId => userId;

        public string? Email => null;

        public bool IsAuthenticated => true;
    }
}
