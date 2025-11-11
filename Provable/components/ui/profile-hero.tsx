"use client";
import React from 'react';
import { cn } from "@/lib/utils";
import { Text } from './text';
import { Avatar } from './avatar';
import { Badge } from './badge';

export interface ProfileHeroProps {
  name: string;
  bio?: string;
  avatar?: string;
  status?: 'active' | 'busy' | 'away';
  joinedDate?: string;
  location?: string;
  className?: string;
}

export function ProfileHero({
  name,
  bio,
  avatar,
  status = 'active',
  joinedDate,
  location,
  className,
}: ProfileHeroProps) {
  const getStatusBadge = () => {
    switch (status) {
      case 'active':
        return <Badge variant="success" size="small">Active</Badge>;
      case 'busy':
        return <Badge variant="warning" size="small">Busy</Badge>;
      case 'away':
        return <Badge variant="info" size="small">Away</Badge>;
      default:
        return null;
    }
  };

  return (
    <div
      className={cn(
        "bg-[#1E1E1E] border border-[#757575] rounded-lg p-6",
        "flex flex-col items-center text-center space-y-4",
        className
      )}
    >
      {/* Avatar */}
      <div className="relative">
        <Avatar 
          src={avatar} 
          name={name} 
          size="xl"
          className="w-20 h-20"
        />
        {status && (
          <div className="absolute -bottom-1 -right-1">
            {getStatusBadge()}
          </div>
        )}
      </div>

      {/* Name */}
      <Text size="xl" weight="bold" className="text-[#FFFFFF]">
        {name}
      </Text>

      {/* Bio */}
      {bio && (
        <Text size="sm" color="secondary" className="text-[#B0B0B0] max-w-md">
          {bio}
        </Text>
      )}

      {/* Additional Info */}
      <div className="flex flex-col space-y-1 text-center">
        {joinedDate && (
          <Text size="xs" color="secondary" className="text-[#B0B0B0]">
            Joined {joinedDate}
          </Text>
        )}
        {location && (
          <Text size="xs" color="secondary" className="text-[#B0B0B0]">
            📍 {location}
          </Text>
        )}
      </div>
    </div>
  );
}