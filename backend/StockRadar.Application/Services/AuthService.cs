using StockRadar.Application.Abstractions;
using StockRadar.Application.Common;

namespace StockRadar.Application.Services;
public sealed class AuthService(
    IUserRepository users,
    IPasswordHasher passwordHasher,
    ITokenService tokenService,
    IRefreshTokenStore refreshTokens) : IAuthService
{
    private static string NormalizeLoginEmail(string email)
    {
        var normalized = email.Trim().ToLowerInvariant();
        if (!normalized.Contains('@'))
            normalized = $"{normalized}@juice.local";
        return normalized;
    }

    public async Task<AuthResult> RegisterAsync(
        string email,
        string password,
        string displayName,
        CancellationToken cancellationToken = default)
    {
        var normalized = NormalizeLoginEmail(email);
        var existing = await users.FindByEmailAsync(normalized, cancellationToken);
        if (existing is not null)
            throw new AppException("Conflict", "Email đã được sử dụng.", 409);

        var hash = passwordHasher.Hash(password);
        var user = await users.CreateAsync(normalized, hash, displayName.Trim(), cancellationToken);
        var token = tokenService.CreateToken(user);

        return new AuthResult(user.Id, user.Email, user.DisplayName, token);
    }

    public async Task<AuthResult?> LoginAsync(
        string email,
        string password,
        string? deviceId = null,
        CancellationToken cancellationToken = default)
    {
        var normalized = NormalizeLoginEmail(email);
        var user = await users.FindByEmailAsync(normalized, cancellationToken);
        if (user is null || !passwordHasher.Verify(password, user.PasswordHash))
            return null;

        // Tài khoản khách và app bản cũ (không gửi mã máy) chỉ nhận token truy cập, không có phiên làm mới (spec 022, C7).
        if (user.Id == GuestUser.Id || string.IsNullOrWhiteSpace(deviceId))
            return new AuthResult(user.Id, user.Email, user.DisplayName, tokenService.CreateToken(user));

        var issued = await refreshTokens.IssueAsync(user.Id, deviceId, cancellationToken);
        return new AuthResult(
            user.Id, user.Email, user.DisplayName,
            tokenService.CreateToken(user, issued.SessionId),
            issued.Token, issued.ExpiresAtUtc);
    }

    /// <inheritdoc/>
    public async Task<AuthResult?> RefreshAsync(
        string refreshToken,
        string deviceId,
        CancellationToken cancellationToken = default)
    {
        var rotated = await refreshTokens.RotateAsync(refreshToken, deviceId, cancellationToken);
        if (rotated is null)
            return null;

        var user = await users.FindByIdAsync(rotated.UserId, cancellationToken);
        if (user is null || user.Id == GuestUser.Id)
        {
            await refreshTokens.RevokeSessionAsync(rotated.UserId, rotated.SessionId, cancellationToken);
            return null;
        }

        return new AuthResult(
            user.Id, user.Email, user.DisplayName,
            tokenService.CreateToken(user, rotated.SessionId),
            rotated.Token, rotated.ExpiresAtUtc);
    }

    /// <inheritdoc/>
    public Task<bool> RevokeSessionAsync(Guid userId, Guid sessionId, CancellationToken cancellationToken = default) =>
        refreshTokens.RevokeSessionAsync(userId, sessionId, cancellationToken);

    /// <inheritdoc/>
    public Task RevokeAllSessionsAsync(Guid userId, CancellationToken cancellationToken = default) =>
        refreshTokens.RevokeAllAsync(userId, cancellationToken);
}
