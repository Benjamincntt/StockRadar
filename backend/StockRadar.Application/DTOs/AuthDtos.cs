namespace StockRadar.Application.DTOs;

public record RegisterRequest(string Email, string Password, string DisplayName);

public record LoginRequest(string Email, string Password, string? DeviceId = null);

public record RefreshTokenRequest(string RefreshToken, string DeviceId);

public record AuthResponseDto(
    Guid UserId,
    string Email,
    string DisplayName,
    string Token,
    string? RefreshToken = null,
    DateTime? RefreshTokenExpiresAtUtc = null);
