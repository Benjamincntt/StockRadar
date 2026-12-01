using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using StockRadar.Application.Abstractions;
using StockRadar.Application.DTOs;

namespace StockRadar.Api.Controllers;

[ApiController]
[Route("api/v1/auth")]
[Produces("application/json")]
[Tags("Auth")]
public sealed class AuthController(IAuthService auth, ICurrentUserService currentUser) : ControllerBase
{
    private const int MaxDeviceIdLength = 128;
    private const int MaxRefreshTokenLength = 200;

    [HttpPost("tokens")]
    [AllowAnonymous]
    [EnableRateLimiting("dang-nhap")]
    [ProducesResponseType(typeof(AuthResponseDto), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status401Unauthorized)]
    [ProducesResponseType(StatusCodes.Status429TooManyRequests)]
    public async Task<ActionResult<AuthResponseDto>> CreateToken(
        [FromBody] LoginRequest request,
        CancellationToken cancellationToken)
    {
        if (request.DeviceId is { Length: > MaxDeviceIdLength })
            return Problem(statusCode: StatusCodes.Status400BadRequest, title: "Mã máy không hợp lệ.");

        // SECURITY: policy "dang-nhap" giới hạn 5 lần/60 giây mỗi IP; gỡ attribute này là dò được mật khẩu vô hạn.
        var result = await auth.LoginAsync(request.Email, request.Password, request.DeviceId, cancellationToken);
        if (result is null)
            return Unauthorized();

        return Ok(ToDto(result));
    }

    /// <summary>Đổi token làm mới lấy cặp token mới (spec 022). Không cần JWT vì token truy cập có thể đã hết hạn.</summary>
    /// <param name="request">Token làm mới và mã máy app đang giữ.</param>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>200 kèm cặp token mới; 400 thiếu dữ liệu; 401 token không dùng được.</returns>
    [HttpPost("tokens/refresh")]
    [AllowAnonymous]
    [EnableRateLimiting("lam-moi-phien")]
    [ProducesResponseType(typeof(AuthResponseDto), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status401Unauthorized)]
    [ProducesResponseType(StatusCodes.Status429TooManyRequests)]
    public async Task<ActionResult<AuthResponseDto>> RefreshToken(
        [FromBody] RefreshTokenRequest request,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(request.RefreshToken) || request.RefreshToken.Length > MaxRefreshTokenLength
            || string.IsNullOrWhiteSpace(request.DeviceId) || request.DeviceId.Length > MaxDeviceIdLength)
            return Problem(statusCode: StatusCodes.Status400BadRequest, title: "Thiếu token làm mới hoặc mã máy.");

        // SECURITY: policy "lam-moi-phien" giới hạn số lần thử mỗi IP; gỡ attribute này là dò được token làm mới không giới hạn.
        var result = await auth.RefreshAsync(request.RefreshToken, request.DeviceId, cancellationToken);
        if (result is null)
            return Unauthorized();

        return Ok(ToDto(result));
    }

    /// <summary>Thu hồi phiên của máy đang gọi, dùng khi bấm Đăng xuất.</summary>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>204 đã thu hồi; 409 JWT cũ không có mã phiên.</returns>
    [HttpPost("tokens/revoke")]
    [ProducesResponseType(StatusCodes.Status204NoContent)]
    [ProducesResponseType(StatusCodes.Status401Unauthorized)]
    [ProducesResponseType(StatusCodes.Status409Conflict)]
    public async Task<IActionResult> RevokeToken(CancellationToken cancellationToken)
    {
        // SECURITY: mã phiên và người dùng chỉ lấy từ JWT đã ký, không nhận từ body, để không thu hồi nhầm phiên của máy khác.
        var sessionText = User.FindFirstValue(AuthClaims.SessionId) ?? User.FindFirstValue(ClaimTypes.Sid);
        if (!Guid.TryParse(sessionText, out var sessionId))
            return Problem(statusCode: StatusCodes.Status409Conflict, title: "Phiên này không có token làm mới để thu hồi.");

        await auth.RevokeSessionAsync(currentUser.UserId, sessionId, cancellationToken);
        return NoContent();
    }

    /// <summary>Thu hồi mọi phiên trên mọi máy của người dùng, dùng khi mất máy.</summary>
    /// <param name="cancellationToken">Huỷ thao tác.</param>
    /// <returns>204 đã thu hồi.</returns>
    [HttpPost("tokens/revoke-all")]
    [ProducesResponseType(StatusCodes.Status204NoContent)]
    [ProducesResponseType(StatusCodes.Status401Unauthorized)]
    public async Task<IActionResult> RevokeAllTokens(CancellationToken cancellationToken)
    {
        await auth.RevokeAllSessionsAsync(currentUser.UserId, cancellationToken);
        return NoContent();
    }

    /// <summary>Đổi kết quả đăng nhập sang DTO trả về client.</summary>
    /// <param name="result">Kết quả từ dịch vụ.</param>
    /// <returns>DTO.</returns>
    private static AuthResponseDto ToDto(AuthResult result) => new(
        result.UserId, result.Email, result.DisplayName, result.Token,
        result.RefreshToken, result.RefreshTokenExpiresAtUtc);
}
