%% unit tests for nvs_entry module
%% This is part of eee_tools
%%
%% Copyright (c) 2026 Winford (Uncle Grumpy) <winford@object.stream>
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
%% SPDX-FileCopyrightText: 2026 Winford (Uncle Grumpy) <winford@object.stream>
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later

-module(nvs_entry_tests).
-include_lib("eunit/include/eunit.hrl").
-include("esp_nvs.hrl").

-ifdef(TEST).
-compile(export_all).
-endif.

build_test_nvs_binary() ->
    {NsEntry, NsIdx1} = nvs_entry:encode(<<"myns">>, namespace, u8, ignored, 0),
    {DataEntry, _NsIdx2} = nvs_entry:encode(<<"key1">>, data, binary, <<"hello">>, NsIdx1),
    {DataEntry2, _NsIdx3} = nvs_entry:encode(<<"key2">>, data, binary, <<"world">>, NsIdx1),
    <<NsEntry:32/binary, DataEntry/binary, DataEntry2/binary>>.

nvs_decode_all_test() ->
    NvsBin = build_test_nvs_binary(),
    Result = nvs_entry:decode_all(NvsBin),
    ?assertEqual(1, map_size(Result)),
    %% Namespace key is a binary atom (padded/reversed key bytes)
    [NsKey | _] = maps:keys(Result),
    ?assert(is_atom(NsKey)),
    NsMap = maps:get(NsKey, Result),
    ?assertEqual(<<"hello">>, maps:get(<<"key1">>, NsMap)),
    ?assertEqual(<<"world">>, maps:get(<<"key2">>, NsMap)).

nvs_decode_all_empty_test() ->
    ?assert(maps:size(nvs_entry:decode_all(<<>>)) =:= 0).

nvs_encode_maps_test() ->
    Entries = [
        #{key => <<"ns1">>, type => namespace, encoding => u8, value => <<>>},
        #{key => <<"foo">>, type => data, encoding => binary, value => <<"bar">>}
    ],
    Result = nvs_entry:encode_maps(Entries),
    ?assert(is_list(Result)),
    ?assertEqual(2, length(Result)).

nvs_encode_maps_empty_test() ->
    ?assertError({badarg, no_entries}, nvs_entry:encode_maps([])).

nvs_encode_atom_key_test() ->
    {Bin, _} = nvs_entry:encode(mykey, data, binary, <<"val">>, 1),
    ?assert(is_binary(Bin)),
    ?assertEqual(96, byte_size(Bin)).

nvs_encode_atom_value_test() ->
    {Bin, _} = nvs_entry:encode(<<"key">>, data, binary, myatom, 1),
    ?assert(is_binary(Bin)).

nvs_encode_oversized_binary_test() ->
    BigBin = binary:copy(<<0>>, 4001),
    ?assertError(
        {nvs_binary_size_exceeded, _},
        nvs_entry:encode(<<"key">>, data, binary, BigBin, 1)
    ).

nvs_encode_namespace_overflow_test() ->
    ?assertError(
        {namespace_index_exhausted, _},
        nvs_entry:encode(<<"ns">>, namespace, u8, ignored, 255)
    ).

nvs_encode_namespace_valid_test() ->
    {Bin, NewNs} = nvs_entry:encode(<<"myns">>, namespace, u8, ignored, 0),
    ?assert(is_binary(Bin)),
    ?assertEqual(32, byte_size(Bin)),
    ?assertEqual(1, NewNs).

nvs_encode_maps_roundtrip_test() ->
    Entries = [
        #{key => <<"ns1">>, type => namespace, encoding => u8, value => <<>>},
        #{key => <<"key1">>, type => data, encoding => binary, value => <<"val1">>}
    ],
    Result = nvs_entry:encode_maps(Entries),
    ?assert(is_list(Result)),
    %% Verify each entry is 32-byte aligned
    ?assert(lists:all(fun(E) -> (byte_size(E) rem 32) =:= 0 end, Result)).

nvs_list_binary_test() ->
    NvsBin = build_test_nvs_binary(),
    Output = nvs_entry:list(NvsBin),
    ?assert(is_list(Output)).

nvs_list_map_test() ->
    NvsBin = build_test_nvs_binary(),
    Decoded = nvs_entry:decode_all(NvsBin),
    Output = nvs_entry:list(Decoded),
    ?assert(is_list(Output)).

nvs_list_key_from_map_test() ->
    NvsBin = build_test_nvs_binary(),
    Decoded = nvs_entry:decode_all(NvsBin),
    [NsKey | _] = maps:keys(Decoded),
    NsMap = maps:get(NsKey, Decoded),
    %% Keys in the namespace map are binary (from NVS encoding)
    ?assert(maps:is_key(<<"key1">>, NsMap)),
    ?assert(maps:is_key(<<"key2">>, NsMap)),
    ?assertEqual(<<"hello">>, maps:get(<<"key1">>, NsMap)),
    ?assertEqual(<<"world">>, maps:get(<<"key2">>, NsMap)).
