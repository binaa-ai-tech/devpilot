"""Product images."""
import httpx

MAX_BYTES = 5 * 1024 * 1024


async def import_image(url: str) -> bytes:
    """Download the image the shop owner pasted."""
    async with httpx.AsyncClient(timeout=10, follow_redirects=True) as client:
        async with client.stream("GET", url) as response:
            response.raise_for_status()
            data = b""
            async for chunk in response.aiter_bytes():
                data += chunk
                if len(data) > MAX_BYTES:
                    raise ValueError("image is larger than 5 MB")
            return data
