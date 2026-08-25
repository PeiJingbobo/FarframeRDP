pub const CHANNEL_NAME: &str = "Farframe";
pub const PROTOCOL_MAJOR: u16 = 1;
pub const PROTOCOL_MINOR: u16 = 0;
pub const MESSAGE_HELLO: u16 = 1;
pub const MESSAGE_HELLO_ACK: u16 = 2;
pub const MESSAGE_TOUCH_FRAME: u16 = 3;
pub const HEADER_BYTES: usize = 16;
pub const HELLO_PAYLOAD_BYTES: usize = 16;
pub const ACK_PAYLOAD_BYTES: usize = 8;
pub const TOUCH_FRAME_FIXED_BYTES: usize = 16;
pub const TOUCH_CONTACT_BYTES: usize = 6;
pub const MAX_MESSAGE_BYTES: usize = 256;
pub const CAPABILITY_TOUCH_INJECTION: u32 = 1;
pub const SUPPORTED_CAPABILITIES: u32 = CAPABILITY_TOUCH_INJECTION;
pub const MAX_CONTACTS: u16 = 2;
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u16)]
pub enum TouchPhase {
    Begin = 1,
    Update = 2,
    End = 3,
    Cancel = 4,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TouchContact {
    pub id: u16,
    pub x: u16,
    pub y: u16,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TouchFrame {
    pub generation: u64,
    pub phase: TouchPhase,
    pub desktop_width: u16,
    pub desktop_height: u16,
    pub contacts: Vec<TouchContact>,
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

fn get_u64(bytes: &[u8], offset: usize) -> u64 {
    u64::from_le_bytes(bytes[offset..offset + 8].try_into().expect("checked slice"))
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

pub fn decode_touch_frame(bytes: &[u8]) -> Result<TouchFrame, &'static str> {
    if bytes.len() < HEADER_BYTES + TOUCH_FRAME_FIXED_BYTES
        || bytes.len() > MAX_MESSAGE_BYTES
        || &bytes[0..4] != b"FFTL"
    {
        return Err("invalid-touch-frame-length");
    }
    if get_u16(bytes, 4) != PROTOCOL_MAJOR
        || get_u16(bytes, 6) > PROTOCOL_MINOR
        || get_u16(bytes, 8) != MESSAGE_TOUCH_FRAME
        || get_u16(bytes, 10) != 0
    {
        return Err("invalid-touch-frame-header");
    }
    let payload_length =
        usize::try_from(get_u32(bytes, 12)).map_err(|_| "invalid-touch-frame-length")?;
    if payload_length != bytes.len() - HEADER_BYTES {
        return Err("invalid-touch-frame-length");
    }
    let payload = &bytes[HEADER_BYTES..];
    let generation = get_u64(payload, 0);
    let phase = match get_u16(payload, 8) {
        1 => TouchPhase::Begin,
        2 => TouchPhase::Update,
        3 => TouchPhase::End,
        4 => TouchPhase::Cancel,
        _ => return Err("invalid-touch-phase"),
    };
    let count = usize::from(get_u16(payload, 10));
    let desktop_width = get_u16(payload, 12);
    let desktop_height = get_u16(payload, 14);
    if generation == 0
        || count == 0
        || count > usize::from(MAX_CONTACTS)
        || desktop_width == 0
        || desktop_height == 0
        || payload_length != TOUCH_FRAME_FIXED_BYTES + count * TOUCH_CONTACT_BYTES
    {
        return Err("invalid-touch-frame");
    }
    let mut contacts = Vec::with_capacity(count);
    for index in 0..count {
        let offset = TOUCH_FRAME_FIXED_BYTES + index * TOUCH_CONTACT_BYTES;
        let contact = TouchContact {
            id: get_u16(payload, offset),
            x: get_u16(payload, offset + 2),
            y: get_u16(payload, offset + 4),
        };
        if contact.id >= MAX_CONTACTS
            || contact.x >= desktop_width
            || contact.y >= desktop_height
            || contacts
                .iter()
                .any(|item: &TouchContact| item.id == contact.id)
        {
            return Err("invalid-touch-contact");
        }
        contacts.push(contact);
    }
    Ok(TouchFrame {
        generation,
        phase,
        desktop_width,
        desktop_height,
        contacts,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hello_matches_the_cross_language_vector() {
        assert_eq!(
            encode_hello((0, 1, 0), 1, 2),
            vec![
                b'F', b'F', b'T', b'L', 1, 0, 0, 0, 1, 0, 0, 0, 16, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0,
                0, 1, 0, 0, 0, 2, 0, 0, 0,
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
        put_u32(&mut ack, HEADER_BYTES, SUPPORTED_CAPABILITIES);
        put_u32(&mut ack, HEADER_BYTES + 4, u32::from(MAX_CONTACTS));
        assert_eq!(
            decode_hello_ack(&ack),
            Ok(HelloAck {
                accepted_capabilities: 1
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
        assert!(std::panic::catch_unwind(|| encode_hello((0, 1, 0), 0, 2)).is_err());
        assert!(std::panic::catch_unwind(|| encode_hello((0, 1, 0), 1, 1)).is_err());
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

    #[test]
    fn touch_frame_rejects_bad_bounds_and_decodes_vector() {
        let mut frame = vec![0; HEADER_BYTES + TOUCH_FRAME_FIXED_BYTES + 12];
        frame[0..4].copy_from_slice(b"FFTL");
        put_u16(&mut frame, 4, PROTOCOL_MAJOR);
        put_u16(&mut frame, 6, PROTOCOL_MINOR);
        put_u16(&mut frame, 8, MESSAGE_TOUCH_FRAME);
        put_u32(&mut frame, 12, 28);
        frame[HEADER_BYTES..HEADER_BYTES + 8].copy_from_slice(&7_u64.to_le_bytes());
        put_u16(&mut frame, HEADER_BYTES + 8, TouchPhase::Begin as u16);
        put_u16(&mut frame, HEADER_BYTES + 10, 2);
        put_u16(&mut frame, HEADER_BYTES + 12, 1920);
        put_u16(&mut frame, HEADER_BYTES + 14, 1080);
        put_u16(&mut frame, HEADER_BYTES + 16, 0);
        put_u16(&mut frame, HEADER_BYTES + 18, 400);
        put_u16(&mut frame, HEADER_BYTES + 20, 500);
        put_u16(&mut frame, HEADER_BYTES + 22, 1);
        put_u16(&mut frame, HEADER_BYTES + 24, 800);
        put_u16(&mut frame, HEADER_BYTES + 26, 500);
        assert_eq!(decode_touch_frame(&frame).unwrap().contacts.len(), 2);
        put_u16(&mut frame, HEADER_BYTES + 24, 1920);
        assert_eq!(decode_touch_frame(&frame), Err("invalid-touch-contact"));
    }
}
