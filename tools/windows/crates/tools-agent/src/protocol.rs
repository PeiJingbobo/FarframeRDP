pub const CHANNEL_NAME: &str = "Farframe";
pub const PROTOCOL_MAJOR: u16 = 1;
pub const PROTOCOL_MINOR: u16 = 0;
pub const MESSAGE_HELLO: u16 = 1;
pub const MESSAGE_HELLO_ACK: u16 = 2;
pub const HEADER_BYTES: usize = 16;
pub const HELLO_PAYLOAD_BYTES: usize = 16;
pub const ACK_PAYLOAD_BYTES: usize = 8;
pub const MAX_MESSAGE_BYTES: usize = 256;
/// Tools v1 only negotiates the control plane. Future capabilities must be
/// added deliberately with a protocol revision and an end-to-end data path.
pub const SUPPORTED_CAPABILITIES: u32 = 0;
pub const MAX_CONTACTS: u16 = 0;
pub const CHANNEL_PDU_HEADER_BYTES: usize = 8;
pub const CHANNEL_CHUNK_BYTES: usize = 1600;
pub const CHANNEL_PDU_BYTES: usize = CHANNEL_PDU_HEADER_BYTES + CHANNEL_CHUNK_BYTES;
pub const CHANNEL_FLAG_FIRST: u32 = 0x01;
pub const CHANNEL_FLAG_LAST: u32 = 0x02;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HelloAck {
    pub accepted_capabilities: u32,
}

#[derive(Debug, PartialEq, Eq)]
pub struct ChannelChunk<'a> {
    pub first: bool,
    pub last: bool,
    pub payload: &'a [u8],
}

fn put_u16(bytes: &mut [u8], offset: usize, value: u16) {
    bytes[offset..offset + 2].copy_from_slice(&value.to_le_bytes());
}

fn put_u32(bytes: &mut [u8], offset: usize, value: u32) {
    bytes[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
}

fn get_u16(bytes: &[u8], offset: usize) -> u16 {
    u16::from_le_bytes([bytes[offset], bytes[offset + 1]])
}

fn get_u32(bytes: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes([
        bytes[offset],
        bytes[offset + 1],
        bytes[offset + 2],
        bytes[offset + 3],
    ])
}

pub fn encode_hello(version: (u16, u16, u16), capabilities: u32, contacts: u16) -> Vec<u8> {
    assert_eq!(capabilities, SUPPORTED_CAPABILITIES);
    assert_eq!(contacts, MAX_CONTACTS);
    let mut bytes = vec![0; HEADER_BYTES + HELLO_PAYLOAD_BYTES];
    bytes[0..4].copy_from_slice(b"FFTL");
    put_u16(&mut bytes, 4, PROTOCOL_MAJOR);
    put_u16(&mut bytes, 6, PROTOCOL_MINOR);
    put_u16(&mut bytes, 8, MESSAGE_HELLO);
    put_u32(&mut bytes, 12, HELLO_PAYLOAD_BYTES as u32);
    put_u16(&mut bytes, HEADER_BYTES, version.0);
    put_u16(&mut bytes, HEADER_BYTES + 2, version.1);
    put_u16(&mut bytes, HEADER_BYTES + 4, version.2);
    put_u32(&mut bytes, HEADER_BYTES + 8, capabilities);
    put_u16(&mut bytes, HEADER_BYTES + 12, contacts);
    bytes
}

pub fn decode_hello_ack(bytes: &[u8]) -> Result<HelloAck, &'static str> {
    if bytes.len() != HEADER_BYTES + ACK_PAYLOAD_BYTES || bytes.len() > MAX_MESSAGE_BYTES {
        return Err("invalid-length");
    }
    if &bytes[0..4] != b"FFTL" {
        return Err("invalid-magic");
    }
    if get_u16(bytes, 4) != PROTOCOL_MAJOR || get_u16(bytes, 6) > PROTOCOL_MINOR {
        return Err("incompatible-version");
    }
    if get_u16(bytes, 8) != MESSAGE_HELLO_ACK || get_u16(bytes, 10) != 0 {
        return Err("unexpected-message");
    }
    if get_u32(bytes, 12) != ACK_PAYLOAD_BYTES as u32 {
        return Err("invalid-payload-length");
    }
    let accepted_capabilities = get_u32(bytes, HEADER_BYTES);
    if accepted_capabilities != SUPPORTED_CAPABILITIES
        || get_u32(bytes, HEADER_BYTES + 4) != u32::from(MAX_CONTACTS)
    {
        return Err("invalid-capabilities");
    }
    Ok(HelloAck {
        accepted_capabilities,
    })
}

pub fn decode_channel_chunk(bytes: &[u8]) -> Result<ChannelChunk<'_>, &'static str> {
    if bytes.len() < CHANNEL_PDU_HEADER_BYTES || bytes.len() > CHANNEL_PDU_BYTES {
        return Err("invalid-channel-chunk-length");
    }
    let payload_length =
        usize::try_from(get_u32(bytes, 0)).map_err(|_| "invalid-channel-payload-length")?;
    let flags = get_u32(bytes, 4);
    if payload_length > CHANNEL_CHUNK_BYTES
        || payload_length != bytes.len() - CHANNEL_PDU_HEADER_BYTES
    {
        return Err("invalid-channel-payload-length");
    }
    if flags & !(CHANNEL_FLAG_FIRST | CHANNEL_FLAG_LAST) != 0 {
        return Err("invalid-channel-flags");
    }
    Ok(ChannelChunk {
        first: flags & CHANNEL_FLAG_FIRST != 0,
        last: flags & CHANNEL_FLAG_LAST != 0,
        payload: &bytes[CHANNEL_PDU_HEADER_BYTES..],
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hello_matches_the_cross_language_vector() {
        assert_eq!(
            encode_hello((0, 1, 0), 0, 0),
            vec![
                b'F', b'F', b'T', b'L', 1, 0, 0, 0, 1, 0, 0, 0, 16, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0,
                0, 0, 0, 0, 0, 0, 0, 0, 0,
            ]
        );
    }

    #[test]
    fn ack_rejects_malformed_and_unsupported_capabilities() {
        let mut ack = vec![0; HEADER_BYTES + ACK_PAYLOAD_BYTES];
        ack[0..4].copy_from_slice(b"FFTL");
        put_u16(&mut ack, 4, PROTOCOL_MAJOR);
        put_u16(&mut ack, 6, PROTOCOL_MINOR);
        put_u16(&mut ack, 8, MESSAGE_HELLO_ACK);
        put_u32(&mut ack, 12, ACK_PAYLOAD_BYTES as u32);
        assert_eq!(
            decode_hello_ack(&ack),
            Ok(HelloAck {
                accepted_capabilities: 0
            })
        );
        ack[HEADER_BYTES] = 2;
        assert_eq!(decode_hello_ack(&ack), Err("invalid-capabilities"));
        assert_eq!(
            decode_hello_ack(&ack[..ack.len() - 1]),
            Err("invalid-length")
        );
    }

    #[test]
    fn hello_encoder_rejects_future_capabilities_and_contacts() {
        assert!(std::panic::catch_unwind(|| encode_hello((0, 1, 0), 1, 0)).is_err());
        assert!(std::panic::catch_unwind(|| encode_hello((0, 1, 0), 0, 1)).is_err());
    }

    #[test]
    fn channel_chunk_strips_the_windows_dvc_header() {
        let mut pdu = vec![0; CHANNEL_PDU_HEADER_BYTES + 3];
        put_u32(&mut pdu, 0, 3);
        put_u32(&mut pdu, 4, CHANNEL_FLAG_FIRST | CHANNEL_FLAG_LAST);
        pdu[CHANNEL_PDU_HEADER_BYTES..].copy_from_slice(b"ack");
        assert_eq!(
            decode_channel_chunk(&pdu),
            Ok(ChannelChunk {
                first: true,
                last: true,
                payload: b"ack",
            })
        );

        pdu[0] = 4;
        assert_eq!(
            decode_channel_chunk(&pdu),
            Err("invalid-channel-payload-length")
        );
        pdu[0] = 3;
        pdu[4] = 0x80;
        assert_eq!(decode_channel_chunk(&pdu), Err("invalid-channel-flags"));
    }
}
