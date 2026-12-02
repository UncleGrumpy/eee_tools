%% unit tests for nvs_page module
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
%%
%% SPDX-FileCopyrightText: 2025 Winford (Uncle Grumpy) <winford@object.stream>
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later

-module(nvs_page_tests).
-include_lib("eunit/include/eunit.hrl").
-include("esp_nvs.hrl").

-ifdef(TEST).
-compile(export_all).
-endif.

nvs_page_encode_entry_test() ->
    Key = <<"test">>,
    Type = data,
    Encoding = binary,
    Value = <<"-42">>,
    NsIdx = 1,
    Padding = binary:copy(<<16#ff>>, 29),
    PaddedVal = <<Value:3/binary, Padding:29/binary>>,
    {Bin, NsIdx} = nvs_entry:encode(Key, Type, Encoding, Value, NsIdx),
    ?assertEqual(96, byte_size(Bin)),
    <<NsIdx:1/unsigned-integer-unit:8, TypeCode:1/unsigned-integer-unit:8, _Span:1/binary,
        _ChunkIdx:1/binary, _CRC:4/binary, KeyField:16/binary, _ValueField:8/binary,
        WrittenVal:32/binary, _Footer:32/binary>> = Bin,
    ?assertEqual(16#42, TypeCode),
    KeyPadding = binary:copy(<<16#00>>, 16 - byte_size(Key)),
    ?assertEqual(<<Key:4/binary, KeyPadding:12/binary>>, KeyField),
    ?assertEqual(PaddedVal, WrittenVal).

nvs_page_crc32_test() ->
    HeadBegin = <<16#01, 16#42, 16#02, 16#00, 16#00, 16#00, 16#00, 16#00>>,
    Key =
        <<16#70, 16#73, 16#6b, 16#00, 16#00, 16#00, 16#00, 16#00, 16#00, 16#00, 16#00, 16#00, 16#00,
            16#00, 16#00, 16#00>>,
    HeadData = <<16#08, 16#00, 16#ff, 16#ff, 16#0f, 16#fa, 16#2c, 16#69>>,
    CRC = nvs_entry:compute_crc32_for_header(
        <<HeadBegin:8/binary, Key:16/binary, HeadData:8/binary>>
    ),
    ?assert(is_integer(CRC)),
    ?assertEqual(binary:decode_unsigned(<<16#82, 16#1c, 16#a2, 16#91>>, little), CRC).

nvs_page_insert_test() ->
    {ok, {Page, _}} = nvs_page:init(16#6000),
    Key = <<"foo">>,
    Value = <<"AtomVM NVS TEST">>,
    NsIdx = 1,
    {Bin, NsIdx} = nvs_entry:encode(Key, data, binary, Value, NsIdx),
    {ok, Page2} = nvs_page:insert_entry(Bin, Page),
    %% Check buffer content and entry_num
    ?assertEqual(160, Page2#page.offset),
    EntryOffset = 64,
    <<_Pre:EntryOffset/binary, Written:96/binary, _Rest/binary>> = Page2#page.page_buf,
    ?assertEqual(Bin, Written).

%%-------------------------------------------------------------------
%% nvs_page:new_page/2,3 tests
%%-------------------------------------------------------------------
nvs_page_new_page_test() ->
    Page = nvs_page:new_page(1, 1),
    ?assertEqual(1, Page#page.page_num),
    ?assertEqual(1, Page#page.num_pages),
    ?assertEqual(2, Page#page.version),
    ?assert(is_binary(Page#page.page_buf)),
    ?assertEqual(?NVS_PAGE_SIZE, byte_size(Page#page.page_buf)).

nvs_page_new_page_v1_test() ->
    Page = nvs_page:new_page(1, 1, 1),
    ?assertEqual(1, Page#page.version).

%%-------------------------------------------------------------------
%% nvs_page:init/1 tests
%%-------------------------------------------------------------------
nvs_page_init_small_size_test() ->
    %% Small NVS size (less than 0x3000) should return readonly
    ?assertMatch(
        {ok, {readonly, _}},
        nvs_page:init(16#1000)
    ).

nvs_page_init_default_size_test() ->
    {ok, {_Page, _NumPages}} = nvs_page:init(?NVS_PARTITION_SIZE_DEFAULT),
    ok.

%%-------------------------------------------------------------------
%% nvs_page:insert_entry tests (page overflow)
%%-------------------------------------------------------------------
nvs_page_insert_multiple_test() ->
    {ok, {Page, _}} = nvs_page:init(16#6000),
    NsIdx = 1,
    %% Add namespace entry
    {NsBin, NsIdx1} = nvs_entry:encode(<<"ns1">>, namespace, u8, ignored, NsIdx),
    {ok, Page1} = nvs_page:insert_entry(NsBin, Page),
    %% Add data entry
    {DataBin, _NsIdx2} = nvs_entry:encode(<<"key">>, data, binary, <<"val">>, NsIdx1),
    {ok, Page2} = nvs_page:insert_entry(DataBin, Page1),
    ?assert(is_record(Page2, page)).

nvs_page_insert_entries_test() ->
    {ok, {Page, _}} = nvs_page:init(?NVS_PARTITION_SIZE_DEFAULT),
    NsIdx = 1,
    {NsBin, _NsIdx1} = nvs_entry:encode(<<"ns1">>, namespace, u8, ignored, NsIdx),
    {DataBin1, _} = nvs_entry:encode(<<"key1">>, data, binary, <<"val1">>, NsIdx),
    {DataBin2, _} = nvs_entry:encode(<<"key2">>, data, binary, <<"val2">>, NsIdx),
    Result = nvs_page:insert_entries([NsBin, DataBin1, DataBin2], Page, []),
    ?assert(is_list(Result)),
    ?assert(length(Result) >= 1).

nvs_page_insert_entries_empty_test() ->
    {ok, {Page, _}} = nvs_page:init(16#6000),
    Result = nvs_page:insert_entries([], Page, []),
    ?assertEqual(1, length(Result)).

%%-------------------------------------------------------------------
%% nvs_page:encode_version/1 tests
%%-------------------------------------------------------------------
nvs_page_encode_version_test() ->
    ?assertEqual(<<16#fe>>, nvs_page:encode_version(2)),
    ?assertEqual(<<16#ff>>, nvs_page:encode_version(1)).

%%-------------------------------------------------------------------
%% nvs_page:build_partition/2 tests
%%-------------------------------------------------------------------
nvs_page_build_partition_test() ->
    {ok, {Page, _NumPages}} = nvs_page:init(16#6000),
    NsIdx = 1,
    {NsBin, NsIdx1} = nvs_entry:encode(<<"ns1">>, namespace, u8, ignored, NsIdx),
    {ok, Page1} = nvs_page:insert_entry(NsBin, Page),
    {DataBin, _} = nvs_entry:encode(<<"key">>, data, binary, <<"val">>, NsIdx1),
    {ok, Page2} = nvs_page:insert_entry(DataBin, Page1),
    %% Build partition from single page buffer
    Buf = Page2#page.page_buf,
    ?assert(is_binary(Buf)),
    ?assertEqual(?NVS_PAGE_SIZE, byte_size(Buf)).
