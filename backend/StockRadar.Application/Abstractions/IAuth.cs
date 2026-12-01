namespace StockRadar.Application.Abstractions;

public interface ICurrentUserService
{
    Guid UserId { get; }
    string? Email { get; }
    bool IsAuthenticated { get; }
}

public interface IUserRepository
{
    Task<UserAccount?> FindByEmailAsync(string email, CancellationToken cancellationToken = default);
    Task<UserAccount?> FindByIdAsync(Guid id, CancellationToken cancellationToken = default);
    Task<UserAccount> CreateAsync(string email, string passwordHash, string displayName, CancellationToken cancellationToken = default);
    Task EnsureGuestUserAsync(CancellationToken cancellationToken = default);
    Task EnsureAdminUserAsync(string passwordHash, CancellationToken cancellationToken = default);
}

public sealed record UserAccount(Guid Id, string Email, string PasswordHash, string DisplayName);

public interface IAuthService
{
    Task<AuthResult> RegisterAsync(string email, string password, string displayName, CancellationToken cancellationToken = default);

    /// <summary>Đăng nhập; có mã máy thì cấp thêm token làm mới (spec 022).</summary>
    /// <param name="email">Email hoặc tên đăng nhập.</param>
    /// <param name="password">Mật khẩu.</param>
    /// <param name="deviceId">Mã máy do app sinh; null hoặc rỗng thì chỉ cấp token truy cập.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>Kết quả đăng nhập; null nếu sai email / mật khẩu.</returns>
    Task<AuthResult?> LoginAsync(string email, string password, string? deviceId = null, CancellationToken cancellationToken = default);

    /// <summary>Đổi token làm mới lấy cặp token mới.</summary>
    /// <param name="refreshToken">Token làm mới client đang giữ.</param>
    /// <param name="deviceId">Mã máy client đang giữ.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>Cặp token mới; null nếu token làm mới không dùng được.</returns>
    Task<AuthResult?> RefreshAsync(string refreshToken, string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Thu hồi phiên của máy đang gọi.</summary>
    /// <param name="userId">Người dùng lấy từ JWT.</param>
    /// <param name="sessionId">Mã phiên lấy từ claim sid.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>True nếu thu hồi được.</returns>
    Task<bool> RevokeSessionAsync(Guid userId, Guid sessionId, CancellationToken cancellationToken = default);

    /// <summary>Thu hồi mọi phiên trên mọi máy của người dùng.</summary>
    /// <param name="userId">Người dùng lấy từ JWT.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    Task RevokeAllSessionsAsync(Guid userId, CancellationToken cancellationToken = default);
}

public sealed record AuthResult(
    Guid UserId,
    string Email,
    string DisplayName,
    string Token,
    string? RefreshToken = null,
    DateTime? RefreshTokenExpiresAtUtc = null);

public interface ITokenService
{
    /// <summary>Tạo JWT truy cập.</summary>
    /// <param name="user">Người dùng.</param>
    /// <param name="sessionId">Mã phiên token làm mới, ghi vào claim sid để thu hồi đúng máy; null nếu không có phiên.</param>
    /// <returns>JWT đã ký.</returns>
    string CreateToken(UserAccount user, Guid? sessionId = null);
}

public static class AuthClaims
{
    public const string SessionId = "sid";
}

public interface IPasswordHasher
{
    string Hash(string password);
    bool Verify(string password, string hash);
}
