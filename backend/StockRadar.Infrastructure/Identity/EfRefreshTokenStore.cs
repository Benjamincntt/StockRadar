using System.Security.Cryptography;
using System.Text;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using StockRadar.Application.Abstractions;
using StockRadar.Application.Options;
using StockRadar.Infrastructure.Persistence;
using StockRadar.Infrastructure.Persistence.Entities;

namespace StockRadar.Infrastructure.Identity;

/// <summary>Token làm mới lưu trong bảng RefreshToken; luật xoay vòng và thu hồi: specs/022-giu-dang-nhap/spec.md.</summary>
internal sealed class EfRefreshTokenStore(
    ApplicationDbContext db,
    IOptions<JwtOptions> options,
    TimeProvider clock) : IRefreshTokenStore
{
    private const string ReasonRotated = "rotated";
    private const string ReasonReuseDetected = "reuse-detected";
    private const string ReasonDeviceMismatch = "device-mismatch";
    private const string ReasonLogout = "logout";
    private const string ReasonLogoutAll = "logout-all";

    /// <inheritdoc/>
    public async Task<IssuedRefreshToken> IssueAsync(Guid userId, string deviceId, CancellationToken cancellationToken = default)
    {
        var now = clock.GetUtcNow().UtcDateTime;
        var familyId = Guid.NewGuid();
        var token = CreateRawToken();
        var row = NewRow(userId, familyId, deviceId, token, now);
        db.RefreshTokens.Add(row);
        await db.SaveChangesAsync(cancellationToken);
        return new IssuedRefreshToken(familyId, token, row.ExpiresAtUtc);
    }

    /// <inheritdoc/>
    public async Task<RotatedRefreshToken?> RotateAsync(string refreshToken, string deviceId, CancellationToken cancellationToken = default)
    {
        var now = clock.GetUtcNow().UtcDateTime;
        var hash = HashToken(refreshToken);
        var current = await db.RefreshTokens.FirstOrDefaultAsync(row => row.TokenHash == hash, cancellationToken);
        if (current is null)
            return null;

        if (current.RevokedAtUtc is not null)
        {
            // SECURITY: token đã xoay mà bị dùng lại là dấu hiệu bị lộ; chỉ từ chối thì kẻ giữ bản sao vẫn dùng được token mới nhất của chuỗi.
            if (current.RevokedReason == ReasonRotated)
                await RevokeFamilyAsync(current.FamilyId, ReasonReuseDetected, now, cancellationToken);
            return null;
        }

        if (current.ExpiresAtUtc <= now)
            return null;

        if (!string.Equals(current.DeviceId, deviceId, StringComparison.Ordinal))
        {
            await RevokeFamilyAsync(current.FamilyId, ReasonDeviceMismatch, now, cancellationToken);
            return null;
        }

        var token = CreateRawToken();
        var next = NewRow(current.UserId, current.FamilyId, current.DeviceId, token, now);
        current.RevokedAtUtc = now;
        current.RevokedReason = ReasonRotated;
        current.ReplacedByTokenId = next.Id;
        current.ConcurrencyStamp = Guid.NewGuid();
        db.RefreshTokens.Add(next);
        try
        {
            await db.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateConcurrencyException)
        {
            // Request khác vừa xoay cùng token này: coi như dùng lại, thu hồi cả chuỗi (spec 022, US3).
            db.ChangeTracker.Clear();
            await RevokeFamilyAsync(current.FamilyId, ReasonReuseDetected, now, cancellationToken);
            return null;
        }

        return new RotatedRefreshToken(next.UserId, next.FamilyId, token, next.ExpiresAtUtc);
    }

    /// <inheritdoc/>
    public async Task<bool> RevokeSessionAsync(Guid userId, Guid sessionId, CancellationToken cancellationToken = default)
    {
        var rows = await db.RefreshTokens
            .Where(row => row.UserId == userId && row.FamilyId == sessionId)
            .ToListAsync(cancellationToken);
        if (rows.Count == 0)
            return false;

        MarkRevoked(rows, ReasonLogout, clock.GetUtcNow().UtcDateTime);
        await db.SaveChangesAsync(cancellationToken);
        return true;
    }

    /// <inheritdoc/>
    public async Task RevokeAllAsync(Guid userId, CancellationToken cancellationToken = default)
    {
        var rows = await db.RefreshTokens
            .Where(row => row.UserId == userId && row.RevokedAtUtc == null)
            .ToListAsync(cancellationToken);
        MarkRevoked(rows, ReasonLogoutAll, clock.GetUtcNow().UtcDateTime);
        await db.SaveChangesAsync(cancellationToken);
    }

    /// <summary>Thu hồi mọi token chưa thu hồi của một chuỗi.</summary>
    /// <param name="familyId">Mã chuỗi (mã phiên).</param>
    /// <param name="reason">Lý do ghi vào RevokedReason.</param>
    /// <param name="now">Thời điểm thu hồi.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    private async Task RevokeFamilyAsync(Guid familyId, string reason, DateTime now, CancellationToken cancellationToken)
    {
        var rows = await db.RefreshTokens
            .Where(row => row.FamilyId == familyId && row.RevokedAtUtc == null)
            .ToListAsync(cancellationToken);
        MarkRevoked(rows, reason, now);
        await db.SaveChangesAsync(cancellationToken);
    }

    /// <summary>Đánh dấu thu hồi các dòng chưa thu hồi, giữ nguyên lý do của dòng đã thu hồi trước đó.</summary>
    /// <param name="rows">Các dòng token.</param>
    /// <param name="reason">Lý do thu hồi.</param>
    /// <param name="now">Thời điểm thu hồi.</param>
    private static void MarkRevoked(IEnumerable<RefreshTokenEntity> rows, string reason, DateTime now)
    {
        foreach (var row in rows.Where(row => row.RevokedAtUtc is null))
        {
            row.RevokedAtUtc = now;
            row.RevokedReason = reason;
            row.ConcurrencyStamp = Guid.NewGuid();
        }
    }

    /// <summary>Tạo dòng token mới, hạn tính từ lần dùng này.</summary>
    /// <param name="userId">Chủ tài khoản.</param>
    /// <param name="familyId">Mã chuỗi.</param>
    /// <param name="deviceId">Mã máy.</param>
    /// <param name="token">Token gốc, chỉ lưu bản băm.</param>
    /// <param name="now">Thời điểm cấp.</param>
    /// <returns>Dòng chưa lưu.</returns>
    private RefreshTokenEntity NewRow(Guid userId, Guid familyId, string deviceId, string token, DateTime now) => new()
    {
        Id = Guid.NewGuid(),
        UserId = userId,
        TokenHash = HashToken(token),
        FamilyId = familyId,
        DeviceId = deviceId,
        CreatedAtUtc = now,
        LastUsedAtUtc = now,
        ExpiresAtUtc = now.AddDays(options.Value.RefreshTokenDays),
        ConcurrencyStamp = Guid.NewGuid()
    };

    /// <summary>Sinh token ngẫu nhiên 256 bit, mã hoá base64 an toàn cho URL.</summary>
    /// <returns>Token gốc.</returns>
    private static string CreateRawToken() =>
        Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    /// <summary>Băm SHA-256 dạng hex thường; token đủ ngẫu nhiên nên không cần muối.</summary>
    /// <param name="token">Token gốc.</param>
    /// <returns>Chuỗi hex 64 ký tự.</returns>
    internal static string HashToken(string token) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(token)));
}
