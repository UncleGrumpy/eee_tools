%% Entry logic for NVS partition generator
%% This is part of eee_tools
%%
%% Copyright (c) 2025 Winford (Uncle Grumpy) <winford@object.stream>
%% All rights reserved.
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%     http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.
%%
%% SPDX-FileCopyrightText: 2025 Winford (Uncle Grumpy) <winford@object.stream>
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later

%%-------------------------------------------------------------------
%% @doc
%% Non-volatile storage entry handing functions.
%% @since 0.1.0
%% @end
%%-------------------------------------------------------------------
-module(nvs_entry).
-include("esp_nvs.hrl").
-include_lib("kernel/include/file.hrl").

%% TODO: add support for all types, not just AtomVM supported ones.
-export([
    encode/5,
    encode_maps/1,
    decode_all/1,
    list/1,
    list/3
]).

-export_type([
    packed_kv/0,
    ns_idx/0
]).

-define(PAD, <<16#ff>>).
-define(PAD_KEY, <<16#00>>).
-define(BLOB_SPAN_MIN, 2).
-define(BLOB_HEADER_SIZE, 1).

-type packed_kv() :: binary().
%% 32-byte aligned binary, padded if necessary.
-type ns_idx() :: 0..254.

%% Encodes an NVS packed_kv, including CRC

%%===================================================================
%% API Functions
%%===================================================================

-spec encode_maps(KVmaps :: esp_nvs:entry_list()) -> EntryList :: [nvs_entry:packed_kv()].
encode_maps(KVmaps) ->
    encode_maps(KVmaps, 0, []).

-spec encode_maps(
    Entries :: esp_nvs:entry_list() | [],
    NsIdx :: nvs_entry:ns_idx(),
    Acc :: [nvs_entry:packed_kv()] | []
) -> [nvs_entry:packed_kv()].
encode_maps([], _NsIdx, Acc) when length(Acc) >= 1 ->
    lists:reverse(Acc);
encode_maps([], _NsIdx, []) ->
    error({badarg, no_entries});
encode_maps([Entry | Entries], NsIdx, Acc) ->
    Key = maps:get(key, Entry),
    Type = maps:get(type, Entry),
    Encoding = maps:get(encoding, Entry),
    Value = maps:get(value, Entry),
    {BinEntry, NewNs} = nvs_entry:encode(Key, Type, Encoding, Value, NsIdx),
    encode_maps(Entries, NewNs, [BinEntry | Acc]).

%%-----------------------------------------------------------------------------
%% @param Key Name of the key, used during retrieval
%% @param Type `data', `file' or `namespace'
%% @param Encoding encoding type `binary' for entries or `u8' for namespaces
%% @param Value the data to be stored under the given `Key'
%% @param NsIdx the current namespace index value
%% @returns {PackedEntry, NameSpace} or raises an error
%% @doc Encodes a key-value pair, including CRC32, into an NVS entry.
%% @since 0.1.0
%% @end
%%-----------------------------------------------------------------------------
-spec encode(
    Key :: esp_nvs:entry_key(),
    Type :: esp_nvs:entry_type(),
    Encoding :: esp_nvs:encoding(),
    Value :: esp_nvs:entry_value() | term(),
    NsIdx :: ns_idx()
) -> {PackedEntry :: packed_kv(), NameSpace :: ns_idx()}.
encode(Key, Type, Encoding, Value, NsIdx) when is_atom(Key) ->
    encode(atom_to_binary(Key), Type, Encoding, Value, NsIdx);
encode(Key, namespace, _Encoding, _Value, NsIdx) when NsIdx =< 254 ->
    NewNsIdx = NsIdx + 1,
    KeyBin = pad_key(Key),
    Val = pad_primitive(<<NewNsIdx:8>>),
    PreCrc = <<
        16#00:1/unsigned-integer-unit:8,
        16#01:1/unsigned-integer-unit:8,
        16#01:1/unsigned-integer-unit:8,
        16#ff:1/unsigned-integer-unit:8,
        0:32,
        KeyBin:16/binary,
        Val:8/binary
    >>,
    Crc = compute_crc32_for_header(PreCrc),
    {
        <<16#00:8, 16#01:8, 16#01:8, 16#ff:8, Crc:1/little-unsigned-integer-unit:32,
            KeyBin:16/binary, Val:8/binary>>,
        NewNsIdx
    };
encode(Key, namespace, _Encoding, _Value, NsIdx) ->
    error({namespace_index_exhausted, {NsIdx, Key}});
encode(Key, data, binary, Value, NsIdx) when is_list(Value) ->
    Data =
        case filelib:is_file(Value) of
            true ->
                case efile:read(Value) of
                    {ok, Data0} ->
                        Data0;
                    {error, Reason} ->
                        error({read_data_file, Reason})
                end;
            false ->
                list_to_binary(Value)
        end,
    encode(Key, data, binary, Data, NsIdx);
encode(Key, data, binary, Value, NsIdx) when is_binary(Value) andalso byte_size(Value) =< 4000 ->
    %% pad Value data to 32-byte aligned block and calculate CRC needed for data header
    {Span0, PaddedBinValue} = pad_entry(Value),
    DataCrc = ecrc:crc32_le(Value),

    %% create binary data header
    KeyBin = pad_key(Key),
    BinSize = byte_size(Value),
    %% For binary blob header the 8 byte "Value" is (Reserved = <<16#ff, 16#ff>>):
    %% <<Size:1/unsigned-integer-unit:16, Reserved:2/byte, DataCrc32:1/unsigned-integer-unit:32>>
    BlobInfo =
        <<BinSize:1/unsigned-integer-little-unit:16, 16#ffff:16,
            DataCrc:1/unsigned-integer-little-unit:32>>,
    HeadPreCrc = <<
        NsIdx:1/unsigned-integer-unit:8,
        16#42:1/unsigned-integer-unit:8,
        Span0:1/unsigned-integer-unit:8,
        16#00:1/unsigned-integer-unit:8,
        0:32,
        KeyBin:16/binary,
        BlobInfo:8/binary
    >>,
    HeadCrc = compute_crc32_for_header(HeadPreCrc),
    BinaryHead =
        <<NsIdx:8, 16#42:8, Span0:8, 16#00:8, HeadCrc:1/little-unsigned-integer-unit:32,
            KeyBin:16/binary, BlobInfo:8/binary>>,

    %% create binary data footer
    %%  <<Size:4/byte, ChunkCount:1/byte, ChunkStart:1/byte, Rsv:2/byte>>
    BlobIdx =
        <<BinSize:1/unsigned-integer-little-unit:32, 16#01, 16#00, 16#ffff:16>>,
    FooterPreCrc = <<
        NsIdx:1/unsigned-integer-unit:8,
        16#48:1/unsigned-integer-unit:8,
        16#01:1/unsigned-integer-unit:8,
        16#ff:1/unsigned-integer-unit:8,
        0:32,
        KeyBin:16/binary,
        BlobIdx:8/binary
    >>,
    FooterCrc = compute_crc32_for_header(FooterPreCrc),
    BinaryFooter =
        <<NsIdx:8, 16#48:8, 16#01:8, 16#ff:8, FooterCrc:1/little-unsigned-integer-unit:32,
            KeyBin:16/binary, BlobIdx:8/binary>>,
    BlobLen = ((Span0 - 1) * ?NVS_BLOCK_SIZE),

    %% Assemble complete binary data packed_kv
    {<<BinaryHead:32/binary, PaddedBinValue:BlobLen/binary, BinaryFooter:32/binary>>, NsIdx};
encode(Key, data, _Encoding, Atom, NsIdx) when is_atom(Atom) ->
    encode(Key, data, _Encoding, atom_to_binary(Atom), NsIdx);
encode(Key, data, binary, Value, _NsIdx) when is_binary(Value) ->
    error({nvs_binary_size_exceeded, {Key, byte_size(Value)}});
encode(Key, data, Encoding, Value, NsIdx) ->
    display_warning(
        "Encoding ~w found, AtomVM only supports binary blob retrieval,\n"
        "~w will be encoded with term_to_binary/1.\n"
        "The key ~w can be decoded with binary_to_term/1 after retrieval.\n",
        [Encoding, Value, Key]
    ),
    encode(Key, data, binary, term_to_binary(Value), NsIdx).

%%-----------------------------------------------------------------------------
%% @param The NVS binary data to decode
%% @returns A map of namespaces
%% @doc Map NVS partition data to namespaces and key-value pairs.
%%
%% The returned map of namespaces maps each namespace value to a map of
%% key-values under the namespace.
%% @since 0.1.0
%% @end
%%-----------------------------------------------------------------------------
-spec decode_all(Entries :: binary()) -> NamespacedKeyMaps :: map().
decode_all(Entries) ->
    decode_all(Entries, [], #{}).

-spec decode_all(Entries :: binary(), Namespaces :: proplists:proplist(), MappedKeys :: map()) ->
    NamespacedKeyMaps :: map().
decode_all(<<>>, Namespaces, MappedKeys) ->
    remap_idx_to_namespace(Namespaces, MappedKeys);
decode_all(<<Entry:32/binary, Rest/binary>>, Namespaces, MappedKeys) ->
    case Entry of
        <<16#00:8, 16#01:8, 16#01:8, 16#ff:8, _Crc:1/little-unsigned-integer-unit:32,
            Namespace:16/binary, NsIdx:1/little-unsigned-integer-unit:8, _Pad:7/binary>> ->
            BinaryName = remove_padding(key, eee_lib:reverse_endian(Namespace)),
            Name =
                try
                    binary_to_existing_atom(BinaryName)
                catch
                    _:_ -> binary_to_atom(BinaryName)
                end,
            case proplists:get_value(NsIdx, Namespaces, undefined) of
                undefined ->
                    decode_all(Rest, [{NsIdx, Name} | Namespaces], MappedKeys);
                _ ->
                    error({namespace_reuse, Name})
            end;
        <<NsIdx:8, 16#42:8, _Span:1/unsigned-integer-unit:8, 16#00:8,
            _HeadCrc:1/little-unsigned-integer-unit:32, KeyBin:16/binary,
            BinSize:1/unsigned-integer-little-unit:16, 16#ffff:16,
            DataCrc:1/unsigned-integer-little-unit:32>> ->
            KeyName =
                Key = remove_padding(key, KeyBin),
            try
                binary_to_existing_atom(Key)
            catch
                _:_ ->
                    binary_to_atom(Key)
            end,
            % BlobSize = (Span - 1) * ?NVS_BLOCK_SIZE,
            ValPad =
                case BinSize rem 32 of
                    0 -> 0;
                    Rem -> 32 - Rem
                end,
            <<Value:BinSize/binary, _Pad:ValPad/binary, NsIdx:8, 16#48:8, 16#01:8, 16#ff:8,
                _FooterCrc:1/little-unsigned-integer-unit:32, KeyBin:16/binary,
                BinSize:1/unsigned-integer-little-unit:32, 16#01, 16#00, 16#ffff:16,
                Remaining/binary>> = Rest,
            case ecrc:crc32_le(Value) of
                DataCrc ->
                    case maps:get(NsIdx, MappedKeys, undefined) of
                        undefined ->
                            decode_all(Remaining, Namespaces, #{NsIdx => #{KeyName => Value}});
                        Map ->
                            decode_all(Remaining, Namespaces, #{
                                NsIdx => maps:merge(Map, #{KeyName => Value})
                            })
                    end;
                _ ->
                    error({crc32_checksum_mismatch, KeyName})
            end;
        _ ->
            decode_all(Rest, Namespaces, MappedKeys)
    end.

%%-----------------------------------------------------------------------------
%% @param The NVS binary data, path to device or nvs dump file, or decoded
%% mapped values to list
%% @returns A formatted string suitable for display.
%% @doc Get an string of key-value pairs sorted by namespace.
%%
%% The output of this function is suitable for display on the console, or
%% including in a human readable document.
%% @since 0.1.0
%% @end
%%-----------------------------------------------------------------------------
-spec list(Keys :: binary() | map() | string()) -> LIsting :: string().
list(Binary) when is_binary(Binary) ->
    list_all(decode_all(Binary), [], []);
list(Path) when is_list(Path) ->
    try
        case eee_lib:get_input_type(Path) of
            file ->
                case file:read_file_info(Path) of
                    {error, Reason} ->
                        error({file_error, {Path, Reason}});
                    {ok, #file_info{type = device}} ->
                        {"nvs", nvs, Offset, Size, _} = esp_partition:get_info("nvs", Path),
                        {ok, Data} = esp_device_flash:read_at(Offset, Size),
                        list(Data);
                    {ok, #file_info{type = regular}} ->
                        {ok, Data} = efile:read(Path),
                        list(Data);
                    _ ->
                        error({invalid_input, Path})
                end;
            device ->
                EspTool = eee_lib:find_esptool(),
                Dumpfile = eee_lib:get_tempfile("partitions.bin"),
                Log = eee_lib:get_tempfile("esptool.log"),
                esp_device_flash:get_partition_table(EspTool, Path, Dumpfile, Log),
                list(Dumpfile)
        end
    catch
        _:Error:S ->
            error({input_error, {Path, Error}, S})
    end;
list(Maps) when is_map(Maps) ->
    list_all(Maps, maps:keys(Maps), []).

%%-----------------------------------------------------------------------------
%% @param The NVS binary data, path to device or nvs dump file, or decoded
%% mapped values to search
%% @param Namespace the namespace where the key-value is stored
%% @param Key the key to list the value for
%% @returns A formatted string suitable for display.
%% @doc Get an string of key-value pairs sorted by namespace.
%%
%% The output of this function is suitable for display on the console, or
%% including in a human readable document.
%% @since 0.1.0
%% @end
%%-----------------------------------------------------------------------------
-spec list(Binary :: binary() | map() | string(), Namespace :: atom(), Key :: atom()) ->
    Value :: binary() | undefined.
list(Binary, Namespace, Key) when is_list(Namespace) ->
    list(Binary, list_to_atom(string:trim(Namespace, both)), Key);
list(Binary, Namespace, Key) when is_binary(Binary) ->
    NsIdx = lookup_nsidx(Binary, Namespace),
    NsBin = atom_to_binary(Key),
    lookup_key_value(Binary, NsIdx, NsBin);
list(Path, Namespace, Key) when is_list(Path) ->
    try
        case file:read_file_info(Path) of
            {error, Reason} ->
                error({file_error, {Path, Reason}});
            {ok, #file_info{type = device}} ->
                {"nvs", nvs, Offset, Size, _} = esp_partition:get_info("nvs", Path),
                {ok, Data} = esp_device_flash:read_at(Offset, Size),
                lookup_key_value(Data, lookup_nsidx(Data, Namespace), Key);
            {ok, #file_info{type = regular}} ->
                {ok, Data} = efile:read(Path),
                list(Data, Namespace, Key);
            _ ->
                error({invalid_input, Path})
        end
    catch
        _:Error:S ->
            error({input_error, {Path, Error}, S})
    end;
list(Maps, Namespace, Key) when is_map(Maps) ->
    Ns = maps:get(Namespace, Maps),
    maps:get(Key, Ns, undefined).

%%===================================================================
%% Internal Functions
%%===================================================================

%% CRC32 calculation for the header
-spec compute_crc32_for_header(Entry :: packed_kv()) -> CRC32 :: ecrc:crc32_checksum().
compute_crc32_for_header(Entry) ->
    %% CRC is calculated over Header (first 4 bytes), then key/value (bytes 8 to end of data), little-endian
    <<Header:4/binary, _OldCrc:4/binary, DataRest:24/binary>> = Entry,
    CrcData = <<Header:4/binary, DataRest:24/binary>>,
    ecrc:crc32_le(CrcData).

%% Pad (<<16#ff>>) binary values to 32 bytes
-spec pad_entry(Entry :: packed_kv()) -> {Span :: 1..28, PaddedEntry :: binary()}.
pad_entry(Entry) ->
    DataSize = byte_size(Entry),
    {PadLen, Span} =
        case DataSize > ?NVS_BLOCK_SIZE of
            true ->
                PadSize =
                    case DataSize rem ?NVS_BLOCK_SIZE of
                        0 -> 0;
                        Rem -> ?NVS_BLOCK_SIZE - Rem
                    end,
                Blocks =
                    (((DataSize + ?NVS_BLOCK_SIZE - 1) div ?NVS_BLOCK_SIZE) + ?BLOB_HEADER_SIZE),
                {PadSize, Blocks};
            false ->
                {?NVS_BLOCK_SIZE - DataSize, ?BLOB_SPAN_MIN}
        end,
    Pad = binary:copy(?PAD, PadLen),
    {Span, <<Entry:DataSize/binary, Pad:PadLen/binary>>}.

%% Pad (<<16#ff>>) primitive values to 8 bytes
-spec pad_primitive(Value :: binary()) -> PaddedValue :: binary().
pad_primitive(Value) ->
    DataSize = byte_size(Value),
    case DataSize of
        Short when Short < 8 ->
            PadLen = 8 - Short,
            Pad = binary:copy(?PAD, PadLen),
            <<Value:DataSize/binary, Pad/binary>>;
        8 ->
            Value;
        _ ->
            error({value_exceeds_size_limit, Value})
    end.

%% Key padding (<<16#00>>) or truncation, convert binary "Key" of any length to 16 bytes.
-spec pad_key(Key :: binary()) -> esp_nvs:encoded_key().
pad_key(Key) ->
    KeyLen = byte_size(Key),
    case KeyLen > ?NVS_KEY_CHARS of
        true ->
            Truncated = binary:part(Key, 0, ?NVS_KEY_CHARS),
            display_warning(
                "Long key detected, ESP-IDF supports key lengths up to 16 bytes. The key\n"
                "~w has been truncated to\n"
                "~w, beware of name collisions, each key can only be used\n"
                "once per namespace.\n",
                [Key, Truncated]
            ),
            <<Truncated/binary, 0>>;
        false ->
            if
                KeyLen =:= ?NVS_KEY_CHARS ->
                    <<Key/binary, 0>>;
                true ->
                    PadLen = ?NVS_KEY_CHARS + 1 - KeyLen,
                    Pad = binary:copy(?PAD_KEY, PadLen),
                    <<Key:KeyLen/binary, Pad/binary>>
            end
    end.

-spec remove_padding(Type :: key | value, Key :: <<_:128>>) -> binary().
remove_padding(Type, Key) when byte_size(Key) > 0 ->
    % io:format("DEBUG: removing ~s padding from ~p", [Type, Key]),
    Pad =
        case Type of
            key -> 16#00;
            value -> 16#ff
        end,
    try
        case binary:match(Key, <<Pad>>, [{scope, {size(Key), -1}}]) of
            nomatch ->
                Key;
            _Matches ->
                KeyEnd = find_last_non_padding_byte(Key, Pad, byte_size(Key)),
                binary:part(Key, {0, KeyEnd})
        end
    catch
        error:badarg ->
            error({invalid_binary_key, Key})
    end;
remove_padding(_Type, <<>>) ->
    error({decode_error, empty_binary_key}).

-spec find_last_non_padding_byte(Binary :: binary(), PadByte :: 0..255, Pos :: non_neg_integer()) ->
    non_neg_integer().
find_last_non_padding_byte(Binary, PadByte, Pos) when Pos > 0 ->
    case binary:at(Binary, Pos - 1) of
        PadByte ->
            find_last_non_padding_byte(Binary, PadByte, Pos - 1);
        _ ->
            Pos
    end;
find_last_non_padding_byte(_Binary, _PadByte, 0) ->
    0.

-spec remap_idx_to_namespace(Namespaces :: proplists:proplist(), MappedKeys :: map()) ->
    NamespacedKeys :: map().
remap_idx_to_namespace([], MappedKeys) ->
    MappedKeys;
remap_idx_to_namespace([{NsIdx, Name} | Namespaces], MappedKeys) ->
    case maps:get(NsIdx, MappedKeys, undefined) of
        undefined ->
            remap_idx_to_namespace(Namespaces, MappedKeys);
        Map ->
            NamedMap = maps:merge(maps:remove(NsIdx, MappedKeys), #{Name => Map}),
            remap_idx_to_namespace(Namespaces, NamedMap)
    end.

-spec lookup_nsidx(Binary :: binary(), Namespace :: atom() | binary()) -> 1..254 | not_found.
lookup_nsidx(Binary, Namespace) when is_atom(Namespace) ->
    Name = pad_key(atom_to_binary(Namespace)),
    lookup_nsidx(Binary, Name);
lookup_nsidx(Binary, Namespace) when is_binary(Namespace) andalso byte_size(Namespace) =/= 16 ->
    lookup_nsidx(Binary, pad_key(Namespace));
lookup_nsidx(<<>>, _Namespace) ->
    not_found;
lookup_nsidx(
    <<16#00:8, 16#01:8, 16#01:8, 16#ff:8, _Crc:32, Namespace:16/binary,
        NsIdx:1/unsigned-integer-unit:8, _Pad:7/binary, _Rest/binary>>,
    Namespace
) ->
    NsIdx;
lookup_nsidx(<<_Binary:32/binary, Rest/binary>>, Namespace) ->
    lookup_nsidx(Rest, Namespace).

-spec lookup_key_value(Binary :: binary(), NsIdx :: 1..254, Key :: binary() | atom()) ->
    binary() | undefined.
lookup_key_value(Binary, NsIdx, Key) when is_atom(Key) ->
    lookup_key_value(Binary, NsIdx, atom_to_binary(Key));
lookup_key_value(Binary, NsIdx, Key) when byte_size(Key) =/= 16 ->
    lookup_key_value(Binary, NsIdx, pad_key(Key));
lookup_key_value(<<>>, _NsIdx, _Key) ->
    undefined;
lookup_key_value(
    <<NsIdx:8, 16#42:8, _Span:8, 16#00:8, _HeadCrc:1/little-unsigned-integer-unit:32, Key:16/binary,
        BinSize:1/unsigned-integer-little-unit:16, 16#ffff:16,
        DataCrc:1/unsigned-integer-little-unit:32, Value:BinSize/binary, _Rest/binary>>,
    NsIdx,
    Key
) ->
    case ecrc:crc32_le(Value) of
        DataCrc ->
            Value;
        _ ->
            error({crc32_checksum_mismatch, Key})
    end;
lookup_key_value(<<_Entry:32/binary, Rest/binary>>, NsIdx, Key) ->
    lookup_key_value(Rest, NsIdx, Key).

-spec list_all(MappedKeys :: map(), Namespaces :: list(), Acc :: list()) -> List :: string().
list_all(_MappedKeys, [], Acc) ->
    lists:flatten(lists:reverse(Acc));
list_all(MappedKeys, [Namespace | MoreKeys], Acc) ->
    Keys = maps:get(Namespace, MappedKeys),
    NsKeys = io_lib:format("~s\n~s", [Namespace, list_keys(Keys)]),
    list_all(MappedKeys, MoreKeys, [NsKeys | Acc]).

-spec list_keys(KeyVals :: map()) -> string().
list_keys(KeyVals) ->
    list_keys(maps:to_list(KeyVals), []).

list_keys([], Acc) ->
    lists:flatten(lists:reverse(Acc));
list_keys([{K, V} | Keys], Acc) ->
    list_keys(Keys, [io_lib:format("\t~s:~s\n", [K, V]) | Acc]).

-ifdef(TEST).
display_warning(_Fmt, _Args) ->
    ok.
-else.
display_warning(Fmt, Args) ->
    io:format(Fmt, Args).
-endif.
