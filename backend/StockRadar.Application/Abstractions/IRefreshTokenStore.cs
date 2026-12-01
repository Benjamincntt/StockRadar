namespace StockRadar.Application.Abstractions;

/// <summary>Lưu và xoay vòng token làm mới (spec 022). Server chỉ giữ bản băm SHA-256, token gốc chỉ trả về client một lần.</summary>
public interface IRefreshTokenStore
{
    /// <summary>Mở một phiên mới cho máy và cấp token làm mới đầu tiên.</summary>
    /// <param name="userId">Chủ tài khoản.</param>
    /// <param name="deviceId">Mã máy do app tự sinh, dùng để thu hồi đúng máy.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>Mã phiên, token gốc và hạn của token.</returns>
    Task<IssuedRefreshToken> IssueAsync(Guid userId, string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Đổi token làm mới cũ lấy token mới cùng phiên, gia hạn thêm từ lúc này.</summary>
    /// <param name="refreshToken">Token gốc client gửi lên.</param>
    /// <param name="deviceId">Mã máy client gửi lên, phải trùng mã máy lúc cấp.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>Token mới; null nếu token không dùng được (không tồn tại, hết hạn, đã thu hồi, dùng lại, sai máy).</returns>
    Task<RotatedRefreshToken?> RotateAsync(string refreshToken, string deviceId, CancellationToken cancellationToken = default);

    /// <summary>Thu hồi mọi token của một phiên thuộc đúng người dùng.</summary>
    /// <param name="userId">Chủ tài khoản lấy từ JWT, không lấy từ client.</param>
    /// <param name="sessionId">Mã phiên lấy từ claim sid của JWT.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>True nếu tìm thấy phiên của người dùng này.</returns>
    Task<bool> RevokeSessionAsync(Guid userId, Guid sessionId, CancellationToken cancellationToken = default);

    /// <summary>Thu hồi mọi phiên của người dùng trên mọi máy.</summary>
    /// <param name="userId">Chủ tài khoản lấy từ JWT.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    Task RevokeAllAsync(Guid userId, CancellationToken cancellationToken = default);
}

public sealed record IssuedRefreshToken(Guid SessionId, string Token, DateTime ExpiresAtUtc);

public sealed record RotatedRefreshToken(Guid UserId, Guid SessionId, string Token, DateTime ExpiresAtUtc);
