--
-- (C) 2026 Kriss@XIXs.com
--

local tau=math.pi*2

--module
local M={ modname=(...) } ; package.loaded[M.modname]=M
local genes=M

local bitsynth=require("wetgenes.gamecake.fun.bitsynth")


-- recursive filters expect a stream of sequential input
-- create a new one for a blank history or pass in a new note to recalc
genes.refilter_lowpass=function(_n)
	local n,a0,a1,b1
	local recalc=function(_n)
		n=_n
		local f=bitsynth.note_to_freq(n)
		if(f>(bitsynth.sample_rate/2)) then f=bitsynth.sample_rate/2 end

		local w=2*f * math.tan( math.pi*f / bitsynth.sample_rate )
		local t=w/f
		local d=2+t
		a0=( t   ) / d
		a1=( t   ) / d
		b1=( t-2 ) / d

	end
	recalc(_n or 0)

	local v1=0 -- input value history
	local r1=0 -- output result history
	return function(v,_n)
		if n~=_n then recalc(_n) end -- change magic numbers
		local r = a0*v + a1*v1 - b1*r1
		r1,v1=r,v -- history
		return r
	end
end
local refilter_lowpass=genes.refilter_lowpass

genes.refilter_highpass=function(_n)
	local n,a0,a1,b1
	local recalc=function(_n)
		n=_n
		local f=bitsynth.note_to_freq(n)
		if(f>(bitsynth.sample_rate/2)) then f=bitsynth.sample_rate/2 end

		local w=2*f * math.tan( math.pi*f / bitsynth.sample_rate )
		local t=w/f
		local d=2+t
		a0=(  2  ) / d
		a1=( -2  ) / d
		b1=( t-2 ) / d

	end
	recalc(_n or 0)

	local v1=0 -- input value history
	local r1=0 -- output result history
	return function(v,_n)
		if n~=_n then recalc(_n) end -- change magic numbers
		local r = a0*v + a1*v1 - b1*r1
		r1,v1=r,v -- history
		return r
	end
end
local refilter_highpass=genes.refilter_highpass

genes.refilter_highlowpass=function(_nh,_nl)
	local fh=refilter_highpass(_nh)
	local fl=refilter_lowpass(_nl)
	return function(v,_nh,_nl)
		local r=fh(v,_nh)
		r=fl(r,_nl)
		return r
	end
end
local refilter_highlowpass=genes.refilter_highlowpass

-- smooth clip a float of any value to between -1 and +1
-- waves will be deformed progressively and never reach +1-1
-- uses n=n^2/(n^2+0.25) to squish
-- signal is untouched until 0.5 then gets squished
-- this will square off louder waves but is not as instantly harsh as clipping
genes.smooth_clip=function(n)
	if n<0 then
		if n>-0.5 then return n end -- linear
		return -n*n/(n*n+0.25) -- squish
	else
		if n<0.5 then return n end -- linear
		return  n*n/(n*n+0.25) -- squish
	end
end
local smooth_clip=genes.smooth_clip

-- a power function that maintains the sign of the input
-- useful for distorting waves
genes.spow=function(n,p)
	if n<0 then
		return -((-n)^p)
	else
		return n^p
	end
end
local spow=genes.spow

-- shape a wave by a (sign fixed) power function
-- a p of -1 gives you ( n^256 ) makes it pointy
-- a p of  0 gives you ( n^1   ) does nothing
-- a p of  1 gives you ( n^0   ) makes it square
genes.shape_power=function(n,p)
	if p==0 then return n end
	if p<-1 then p=-1 end
	if p> 1 then p= 1 end
	if p<0 then -- turn negative into 1 to 256
		p=256^(-p)
	else
		p=1-p -- invert positive
	end
	if n<0 then
		return -((-n)^p)
	else
		return n^p
	end
end
local shape_power=genes.apply_power

-- mix between a and b by f clamped.
-- f is a fraction where 0 is a and 1 is b
genes.mix=function(a,b,f)
	if f<0 then f=0 end
	if f>1 then f=1 end
	return a*(1-f) + b*f
end
local mix=genes.mix

-- mix between a and b by f clamped.
-- f is a wave where -1 is a and +1 is b
genes.wix=function(a,b,f)
	f=((f+1)/2)
	if f<0 then f=0 end
	if f>1 then f=1 end
	return a*(1-f) + b*f
end
local wix=genes.wix

-- mix between a and b and c by f clamped.
-- f is a wave where -1 is a and 0 is b and +1 is c
genes.wix3=function(a,b,c,f)
	if f<-1 then f=-1 end
	if f> 1 then f= 1 end
	if f<0 then
		return b*(1+f) + a*(-f)
	else
		return b*(1-f) + c*f
	end
end
local wix3=genes.wix3

-- create a delay filter, tlen is size of delay buffer in seconds
-- data *must* be pushed in sequential order at sample_rate
genes.gene_delay=function(tlen)
	local filter={}
	local data={}
	filter.data=data
	local len=math.ceil(tlen*bitsynth.sample_rate)
	if len<1 then len=1 end
	for i=1,len do data[i]=0 end -- empty
	local base=len-1
	-- single sample with tween
	filter.get=function(t) -- t is time from now into the past
		local f=t*bitsynth.sample_rate
		local i=math.floor(f)
		f=f-i
		if i<0 then i=0 end
		if i>(len-1) then i=(len-1) end
		local j=i+1
		if j>(len-1) then j=(len-1) end
		local a=data[ 1+((base+i)%len) ]
		local b=data[ 1+((base+j)%len) ]
		return b*f + a*(1-f) -- smooth pick the value between available samples
	end
	-- box sample
	filter.box=function(l,s) -- s box start, l length of box
		if not s then s=0 end
		local s=math.floor(s*bitsynth.sample_rate)
		local l=math.ceil(l*bitsynth.sample_rate)
		if s<0 then l=l+s s=0 end
		if s>(len-1) then s=(len-1) end
		if l<1 then l=1 end
		if l>(len-s) then l=len-s end
		local a=0
		for i=s,s+l-1 do
			a=a+data[ 1+((base+i)%len) ]
		end
		return a/l -- whole samples only, but average them by length of samples
	end
	-- push a new sample in
	filter.push=function(v)
		base=(base+len-1)%len
		data[1+base]=v
	end
	-- get last sample pushed
	filter.last=function()
		return data[1+base]
	end
	return filter
end
local gene_delay=genes.gene_delay


-- utility and wave/gene functions
-- gene functions create and return a wave object of the requested note
-- wave functions take (time,note) and return a "wave"
-- time must not be negative. it starts at 0 and advances.
-- if note is provided then the wave will be adjusted to this new length
-- whilst maintaining the current phase ( changing the frequency only effects the next sample )


-- create a wave duty function, this squishes a waves time
-- default duty values are all 0.5 and can be dragged left to 0 or right to 1

-- this actually has minimal effect on the output sound, so kinda meh

-- first number is middle of wave ( main duty )
-- last number is phase 0-1
genes.gene_duty=function(d,p)
	if not p then p=0 end -- adjust phase eg 0.25 makes sin become cos
	if not d then d=0.5 end -- defaults to middle of each section, half on half off
	local td
	local recalc=function()
		-- convert into wave time
		td=d
		-- clamp
		if td<0 then td=0 end ; if td>1 then td=1 end
	end
	recalc()
	return function(t,nd,np)
		-- adjust duty
		if nd and nd~=d then
			d=nd
			recalc()
		end
		p=np or p

		t=t%1
		if t==0 then return 0 end -- catch 0 and 1 prevents possible divide by 0
		if     t<=td then -- td cant be 0
			return (((t/td)*0.5)+p)%1
		elseif t<1  then -- td cant be 1
			return ((((t-td)/(1-td))*0.5)+0.5+p)%1
		end
		return (1+p)%1 -- sanity catch 1 
	end
end
local gene_duty=genes.gene_duty

-- first number is middle of wave ( main duty )
-- second (optional) number is middle of left part of wave
-- third (optional) number is middle of right part of wave
-- last number is phase 0-1
genes.gene_dutylr=function(b,a,c,p)
	if not p then p=0 end -- adjust phase eg 0.25 makes sin become cos
	-- defaults to middle of each section, half on half off
	if not a then a=0.5 end
	if not b then b=0.5 end
	if not c then c=0.5 end
	local ta,tb,tc
	local recalc=function()
		-- convert into wave time
		ta=b*a
		tb=b
		tc=1-((1-b)*(1-c))
		-- clamp
		if ta<0 then ta=0 end ; if ta>1 then ta=1 end
		if tb<0 then tb=0 end ; if tb>1 then tb=1 end
		if tc<0 then tc=0 end ; if tc>1 then tc=1 end
	end
	recalc()
	return function(t,nb,na,nc,np)
		-- adjust duty
		if na and na~=a then
			a=na
			if nb and nb~=b then b=nb end
			if nc and nc~=c then c=nc end
			recalc()
		elseif nb and nb~=b then
			b=nb
			if nc and nc~=c then c=nc end
			recalc()
		elseif nc and nc~=c then
			c=nc
			recalc()
		end
		p=np or p

		t=t%1
		if t==0 then return 0 end -- catch 0 and 1 prevents possible divide by 0
		if     t<=ta then -- ta cant be 0
			return ((((t)/(ta))*0.25)+p)%1
		elseif t<=tb then -- tb cant be ta
			return ((((t-ta)/(tb-ta))*0.25)+0.25+p)%1
		elseif t<=tc then -- tc cant be tb
			return ((((t-tb)/(tc-tb))*0.25)+0.5+p)%1
		elseif t<1  then -- tc cant be 1
			return ((((t-tc)/(1 -tc))*0.25)+0.75+p)%1
		end
		return (1+p)%1 -- sanity catch 1 
	end
end
local gene_dutylr=genes.gene_dutylr

-- turn time in seconds into a ramp that increments at the given note
-- so 60hz would be unchanged, 120hz twice as fast etc
-- dynamic changes to the ramp frequency will maintain phase only
genes.ramp_note=function(note)
	note=note or bitsynth.note_1hz
	local ramp={}
	local phase=0
	local freq=bitsynth.note_to_freq(note)
	ramp.set=function(t,n)
		if n and n~=note then -- new note, lock phase at time t
			local new_freq=bitsynth.note_to_freq(n)
			local old_phase=(t*freq+phase)%1 -- current phase
			local new_phase=(t*new_freq)%1 -- new base phase
			phase=(1+old_phase-new_phase)%1 -- fix phase
			freq=new_freq -- new wavelength
			note=n  -- new note
		end
		t=t*freq+phase
		return t
	end
	ramp.reset=function(t) -- keep phase when time is reset to 0
		phase=(t*freq+phase+1)%1
	end
	ramp.get=function(t)
		t=t*freq+phase
		return t
	end
	return ramp
end
local ramp_note=genes.ramp_note

-- at (attack)  is time to reach 1
-- st (sustain) is time to stay at 0 before attack
genes.gene_attack=function(at,st)
	if not st then st=0 end
	if at+st<=0 then return function() return 1 end end
	return function(t)
		if t<=st then return 0 end
		if t<=at+st then return ((t-st)/at) end
		return 1
	end
end
local gene_attack=genes.gene_attack


-- rt (release) is time to reach 0
-- st (sustain) is time to stay at 1 before release
-- times are lengths not absolutes
genes.gene_release=function(rt,st)
	if not st then st=0 end
	return function(t)
		if t<=st then return 1 end
		if t<=st+rt then return 1-((t-st)/rt) end
		return 0
	end
end
local gene_release=genes.gene_release

-- dt is decay time to half amplitude, call with time to get a decay 
-- 0 or less removes decay
genes.gene_decay=function(dt,st)
	if not st then st=0 end
	if dt<=0 then return function() return 1 end end
	return function(t)
		if t<=st then return 1 end
		return 1 / (2^((t-st)/(dt)))
	end
end
local gene_decay=genes.gene_decay

-- create tweens, to manage tween values in this environment
-- returns a tween object and inserts get/set/const into the env for easy use
-- to be self contained pass in tween twice
genes.env_tween=function(env,tween)
	tween=tween or {}
	tween.a={}
	tween.b={}
	tween.ramp=gene_attack(0,0) -- get tween mix over time

	-- set a base value for this and remove dest values
	tween.reset=function(mix)
		if not mix then mix=tween.ramp(env.time) end -- auto mix from current time
		for name,value in pairs(tween.b) do
			env.const( name , env.get(name,mix) ) -- current value of active tweens
		end
	end
	
	-- start a blend of this length
	tween.start=function(length)
		tween.reset( tween.ramp(env.time) ) -- use current global time
		tween.ramp=gene_attack(length,env.time) -- start new blend from now
	end
	
	-- set a value to a constant ( disables any tween )
	env.const=function(name,value)
		env[name]=value -- get is optional
		tween.a[name]=value
		tween.b[name]=nil
	end

	-- set a destination value
	env.set=function(name,value)
		if not tween.a[name] then
			tween.a[name]=env.get(name)
		end
		env[name]=value -- get is optional
		tween.b[name]=value
	end

	-- get a number over time
	env.get=function(name,mix)
		if not mix then mix=tween.ramp(env.time) end -- auto mix from current time
		if mix<=0 then
			return tween.a[name] or env[name]
		end
		if mix>=1 then
			return tween.b[name] or tween.a[name] or env[name]
		end
		local a=tween.a[name] or env[name]
		local b=tween.b[name]
		if not b then return a end -- nothing to mix
		if type(b)~="number" then return b end -- can only tween numbers
		return ( a*(1-mix) ) + ( b*mix )
	end

	-- update tween values
	tween.update=function(param)
		if param.TWEEN then -- start new tween
			tween.start(param.TWEEN)
		end
		for n,v in pairs(param) do -- set new tween destinations
			env.set(n,v)
		end
	end
	
	return tween
end


-- use env vars to build adsr and provide a sustain off function
genes.env_adsr=function(env)
	local adsr={}
	adsr.LENGTH=env.get("SUSTAIN")+env.get("RELEASE")
	local attack=gene_attack( env.get("ATTACK") )
	local decay=gene_decay( env.get("DECAY") )
	local release=gene_release( env.get("RELEASE") , env.get("SUSTAIN") )
	local base=0
	local start=0
	adsr.get=function(t) -- base and start are 0
		return attack(t) * decay(t) * release(t)
	end
	adsr.off=function(t)
		env.const("SUSTAIN",(t or env.time)-start)
		adsr.LENGTH=start+env.get("SUSTAIN")+env.get("RELEASE")
		release=gene_release( env.get("RELEASE") , env.get("SUSTAIN") )
	end
	adsr.restart=function(t,b) -- sustain must be math.huge
		base=b or adsr.get(t)
		start=t
		adsr.get=function(t)
			local ts=t-start
			local a=attack(ts) -- merge base and attack
			return ((base*(1-a))+a) * decay(ts) * release(ts)
		end
		adsr.LENGTH=start+env.get("SUSTAIN")+env.get("RELEASE")
	end
	return adsr
end
local env_adsr=genes.env_adsr


-- create a simple rnd function, no input just next in sequence out
genes.gene_randomise=function(seed)
	local n=seed -- set the seed
	return function() -- get the next number as a value between 0 and 1 inclusive
		n=(n*75)%65537
		return (n-1)/65535
	end
end
local gene_randomise=genes.gene_randomise


genes.gene_rez=function(rez) -- reduce resolution of input to 2*rez+1 values
	return function(t)
		return math.floor( (t*rez) + 0.5 )/rez
	end
end
local gene_rez=genes.gene_rez

genes.rnds={} -- cache
do
	local rnd=genes.gene_randomise(437)
	for i=1,65536 do -- cache 64k set sequence
		genes.rnds[i]=rnd()
	end
end


--[[

	    *        *
	   *  *    * *
	*  *  *   * * *
	*  *  *   *   *
	 *  * * * *   *
	 *    *  *     *
	      * 

 cache a big chunk of random and index it
 
 noise is white in color but crunchy, so has a frequency
 think of it as a square wave but random

]]
 -- steps is the number of values in a white noise wave cycle
genes.wave_noise=function(t,steps,seed)
	local idx=1+(math.floor((t*(steps or 2))+(seed or 0))%65536)
	return (genes.rnds[idx]*2)-1
end
local wave_noise=genes.wave_noise

genes.gene_noise=function(n,steps,seed)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_noise( ramp.get(t) , steps,seed )
	end
	wave.set=function(t,n)
		return wave_noise( ramp.set(t,n) , steps,seed )
	end
	return wave
end


--[[

	   ***
	 **   **
	*       *
	*       *       *
			*       *
			 **   **
			   ***

]]
genes.wave_sin=function(t)
	return math.sin( t*tau  )
end
local wave_sin=genes.wave_sin

genes.gene_sin=function(n)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_sin( ramp.get(t) )
	end
	wave.set=function(t,n)
		return wave_sin( ramp.set(t,n) )
	end
	return wave
end


--[[
	    *
	   * *
	  *   * 
	 *     * 
	*       *       *
			 *     *
			  *   *
			   * *
	            *
]]
genes.wave_triangle=function(t)
	t=t%1
	if     t<0.25 then return t*4
	elseif t<0.50 then return 1-((t-0.25)*4)
	elseif t<0.75 then return (t-0.5)*-4
	else               return ((t-0.75)*4)-1
	end
end
local wave_triangle=genes.wave_triangle

genes.gene_triangle=function(n)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_triangle( ramp.get(t) )
	end
	wave.set=function(t,n)
		return wave_triangle( ramp.set(t,n) )
	end
	return wave
end

--[[

		  ***
		**  *
	  **    *
	**      *      **
			*    **  
			*  **    
			***

]]
genes.wave_sawtooth=function(t)
	return (((t+0.5)%1)*2)-1
end
local wave_sawtooth=genes.wave_sawtooth

genes.gene_sawtooth=function(n)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_sawtooth( ramp.get(t) )
	end
	wave.set=function(t,n)
		return wave_sawtooth( ramp.set(t,n) )
	end
	return wave
end

--[[

	***
	*  **
	*    ** 
	*      ***      *
			  **    * 
				**  * 
				  ***

]]
genes.wave_toothsaw=function(t)
	return ((t%1)*-2)+1
end
local wave_toothsaw=genes.wave_toothsaw

genes.gene_toothsaw=function(n)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_toothsaw( ramp.get(t) )
	end
	wave.set=function(t,n)
		return wave_toothsaw( ramp.set(t,n) )
	end
	return wave
end

--[[

	*********
	*       *
	*       *
	*       *       *
			*       *
			*       *
			*********

]]
genes.wave_square=function(t)
	if (t%1)>=0.5 then return -1 end 
	return 1
end
local wave_square=genes.wave_square

genes.gene_square=function(n)
	local ramp=ramp_note(n)
	local wave={}
	wave.get=function(t)
		return wave_square( ramp.get(t) )
	end
	wave.set=function(t,n)
		return wave_square( ramp.set(t,n) )
	end
	return wave
end

-- basic wavenames to number ids
genes.wave_names={
	"sin",
	"triangle",
	"square",
	"sawtooth",
	"toothsaw",
	"noise",
}
for n,s in ipairs(genes.wave_names) do genes.wave_names[s]=n end

genes.wave=function(n,...)
	if type(n)~="string" then -- name or number
		n=genes.wave_names[n or 1] or genes.wave_names[1]
	end
	return (genes["wave_"..n])(...)
end

genes.gene_wave=function(n,...)
	if type(n)~="string" then -- name or number
		n=genes.wave_names[n or 1] or genes.wave_names[1]
	end
	return (genes["gene_"..n])(...)
end



-- tracker helpers

genes.bar_start=function(env,bar)
	local param={}
	param.lua=[==[

active={}

packet={}
packet_index=0

time=0

render = function()
	env:bar_command()
	return env:bar_render()
end

]==]
	local bar=bitsynth.env_init(bar,param)
	env.active[bar.ID]=bar
	bar.beat=bar.beat or 1/16 -- time in seconds between commands/beats
	-- we have no half beats etc so this must be inflated
	-- eg if you need half notes, double the number of "beats" so a full note becomes two "beats" etc
	bar.packet_size=math.ceil(bar.sample_rate*bar.beat) -- samples between commands
	bar.packet={}
	bar.packet_idx=0
	bar.LENGTH=((bar.packet_size*#bar.commands)*env.sample_time)
	return bar
end

genes.bar_command=function(env)

	local command=env.commands[ env.command_idx ]
	if not command then return end -- end of control

	local num=tonumber(command)
PRINT(env.command_idx,command,num)

	local param={} -- command put values in here to change how sound is played
	for n,v in pairs(env.param) do param[n]=v end -- merge defaults
	
	local notes={} -- trigger these notes after setting all params

-- split into numbers with optional letter prefixes
-- each prefix represents a command and the number is its decimal integer argument
-- an empty prefix, ie just a number, is the default "play note" command
-- punctuation can be used for nops, commands are handled left to right
-- so multiple args can be remembered from previous commands 
	for a,d in command:gmatch("([%a]*)(%-?[%d]+)") do
		local n=tonumber(d,10)
		a=a:upper() -- force uppercase
--RINT("got",a,n)
		if a=="" and n then -- trigger play ( may trigger multiple notes at once )
			notes[#notes+1]=n
		else -- lookup callbacks to collect params
			local f=env[a]
			if type(f)=="function" then
--RINT("func",a,n)
				local ok,err = pcall( f , env , param , n ) -- call function to set param values using n
				if not ok then PRINT(err) end
			end
		end
	end
	
	if notes[1] then
		for i,note in ipairs(notes) do -- possibly multiple notes, eg a chord
			local oct=math.floor(note/#env.keys)*12 -- go up/down an octave when we run out of keys
			local sound_idx=1
			param.NOTE=env.keys[ (note%#env.keys)+1 ]+oct -- adjust note using keys
			for i,ks in ipairs(env.keysplit or {}) do  -- split keyboard at these notes ( must be high to low )
				if (not ks[1]) or (ks[1]<=param.NOTE) then -- apply to notes of this value and above
					if ks[2] then
						param.NOTE=param.NOTE+ks[2] -- adjust note
					else
						param.NOTE=nil -- default note
					end
					sound_idx=ks[3] or 1 -- use this sound for this note
					break
				end
			end
			if type(param.ID)=="number" then -- add note to number IDs for unique ish IDs
				param.ID=param.ID+param.NOTE
			end
			if param.ID then -- start/adjust by this ID ( breaks chords , they would need to be in instrument )
				local sound=env.active[param.ID]
				if sound then
					if sound.update then -- if we can update params
						sound.update(param)
					end
				else
					local sound=bitsynth.sound_init(env.sounds[sound_idx],param)
					sound.time=0
					sound.packet_size=env.packet_size -- adjust to bar size
					env.active[sound.ID]=sound
					env.SOUND=sound
				end
			else
				local sound=bitsynth.sound_init(env.sounds[sound_idx],param)
				sound.time=0
				sound.packet_size=env.packet_size -- adjust to bar size
				env.active[sound.ID]=sound
				env.SOUND=sound
			end
		end
	else
		if param.ID and env.active[param.ID] then -- update only
			local sound=env.active[param.ID]
			if sound.update then -- if can update params
				sound.update(param)
			end
		else
			local sound=env.SOUND
			if sound and sound.update then -- if can update params
				env.active[sound.ID]=sound -- re activate
				sound.update(param)
			end
		end
	end

	env.command_idx=env.command_idx+1 -- advance index
	return command
end

-- sounds into bar
genes.bar_render=function(env)

	env.packet={}
	env.packet_index=0

	-- remove finished sounds and generate new packets
	for nsound,sound in pairs(env.active) do
		if ( sound.LENGTH or 0 ) < sound.time then -- finished with
			env.active[nsound]=nil
		else
			sound.render() -- generate packet for each sound
		end
	end

	-- combine all packets
	for pi=1,env.packet_size do
		local a=0
		for nsound,sound in pairs(env.active) do
			a=a+sound.packet[pi] -- accumulate
		end
		env.packet[pi]=a
	end

	env.time=env.time+env.packet_size*env.sample_time
	

	return env.packet

end

-- bars into track
genes.track_render=function(env)

	env.packet={}
	env.packet_index=0

	-- create packet from playing sounds
	for pi=1,env.packet_size do
		local a=0
		for nbar,bar in pairs(env.active) do -- track only plays bars
			local d=bar.packet[bar.packet_index+1]
			if not d then
				bar.render() -- generate more
				d=bar.packet[bar.packet_index+1]
			end
			bar.packet_index=bar.packet_index+1
			a=a+d
		end
		env.packet[pi]=a
	end

	-- remove finished bars
	for nbar,bar in pairs(env.active) do
		if ( bar.LENGTH or 0 ) < bar.time then -- finished bar
			if not next(bar.active) then -- finished all sounds
				env.active[nbar]=nil -- remove bar
			end
		end
	end

	env.time=env.time+env.packet_size*env.sample_time

	return env.packet

end

-- find sound in a track
genes.track_find_sound=function(env,name)
	local sidx=1
	local pidx=1

	local a,b=name:match("(.*)/(.*)")
	local an=tonumber(a,10)
	local bn=tonumber(b,10)
	print(an,"/",bn)
	if an then
		sidx=an
	else -- find by name
	end
	if bn then
		pidx=bn
	else -- find by name
	end

	local sound=env.sound_bank[sidx]
	local param=sound.params[pidx]
	local it={}
	for n,v in pairs(sound) do
		it[n]=it[n] or v
	end
	for n,v in pairs(param) do
		it[n]=it[n] or v
	end
	it.params=nil -- skip params
	return it
end

-- init bars in a track
genes.track_bars_init=function(env,bars)
	do -- inherit bar options from all lower bars
		local def={}
		local reset=function()
			def={}
			def.keys=60
			-- set default control functions
			local clamp=function(n,mn,mx)
				if n<mn then n=mn end
				if n>mx then n=mx end
				return n
			end
			local commands={
				-- adjust volume of note
				{"V","VOL","VOLUME",f=function(bar,param,num)
					num=num or 100
					param.VOLUME=num/100
				end},
				-- note duration, sustain time in beats
				{"D","DUR","DURATION",f=function(bar,param,num)
					num=num or 1
					param.SUSTAIN=num*bar.beat
				end},
				-- time to tween changes (in 100th of a beat) so we can
				-- smoothly slide notes or ramp volume over time
				-- *all* update changes happen over this time, pitch volume etc
				{"T","TWN","TWEEN",f=function(bar,param,num)
					num=num or 0
					param.TWEEN=(num*bar.beat)/100
				end},
				-- vibrato wave, 1=sin etc, CONSTANT
				{" ","VBW","VIB_WAVE",f=function(bar,param,num)
					num=num or 1
					param.VIB_WAVE=num
				end},
				-- vibrato speed, midi note so 0 is about 8hz
				{"S","VBS","VIB_SPEED",f=function(bar,param,num)
					num=num or 0
					param.VIB_SPEED=num
				end},
				-- vibrato pitch, note so 1 is up and down one note, 12 is an octave
				{"P","VBP","VIB_PITCH",f=function(bar,param,num)
					num=num or 1
					param.VIB_PITCH=num
				end},
			}
			for _,com in ipairs(commands) do
				for i,n in ipairs(com) do
					if not def[n] then
						def[n]=com.f
					end
				end
			end
		end
		reset()
		for i,bar in ipairs(bars) do
			if bar.reset then reset() end
			for n,v in pairs(bar) do def[n]=v end -- replace
			def.reset=nil -- remove reset flag
			-- keys could be eg the 7 white notes only C4-B4 {60,62,64,65,67,69,71}
			-- the frequencies of which roughly increase like so +0,+1/8,+1/4,+1/3,+1/2,+2/3,+7/8
			if type(def.keys)=="number" then --  a single number auto expands into 12 notes
				local b=def.keys
				local k={}
				for i=0,11 do k[#k+1]=b+i end
				def.keys=k
			end
			for n,v in pairs(def) do bar[n]=v end -- merge
		end
	end
	for i,bar in ipairs(bars) do -- lookup sounds in sound_bank by name
		for i,v in ipairs(bar.sounds) do
			bar.sounds[i]=env:track_find_sound(v) -- used to init a sound
		end
		bar.command_idx=1
		bar.commands={}
		if type(bar[1])=="string" then -- convert text pattern into commands array of nonwhite strings
			for w in bar[1]:gmatch("%S+") do bar.commands[#bar.commands+1]=w end
		end
	end
	
	return bars
end
