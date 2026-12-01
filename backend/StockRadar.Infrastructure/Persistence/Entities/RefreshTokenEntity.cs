namespace StockRadar.Infrastructure.Persistence.Entities;

/// <summary>Một thế hệ token làm mới của một phiên đăng nhập trên một máy; ý nghĩa từng cột: specs/022-giu-dang-nhap/spec.md.</summary>
public sealed class RefreshTokenEntity
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public string TokenHash { get; set; } = "";
    public Guid FamilyId { get; set; }
    public string DeviceId { get; set; } = "";
    public DateTime CreatedAtUtc { get; set; }
    public DateTime LastUsedAtUtc { get; set; }
    public DateTime ExpiresAtUtc { get; set; }
    public DateTime? RevokedAtUtc { get; set; }
    public string? RevokedReason { get; set; }
    public Guid? ReplacedByTokenId { get; set; }
    public Guid ConcurrencyStamp { get; set; }
}
